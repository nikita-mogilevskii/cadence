# Cadence — Design Spec

**Date:** 2026-07-06
**Status:** Approved pending user review

## What

A macOS menu-bar-only app with one job: show which week of the team's
work cycle it is, by name, in the menu bar. Clicking the item opens a
Liquid Glass dropdown panel where the user configures the cycle.

## Requirements

1. Menu bar shows the current week's **name** (text only) — e.g.
   `Week 3` or `Toolup Week`.
2. Before initialisation (first run) and after a cycle ends, the menu
   bar shows **`Ready`**.
3. Cycle length is **6–8 weeks**. User can add/remove weeks, but only
   at the **end** of the list. Add disabled at 8, remove disabled at 6.
4. Weeks are **renameable** inline. Defaults: `Week 1` … `Week N`.
5. Weeks **auto-advance by date**: they roll over on a fixed weekday
   (default **Monday**, configurable) at local midnight.
6. Initialisation: user picks the **current week** and the **rollover
   weekday**. The app back-computes the cycle start from the most
   recent rollover. No need to know when Week 1 began.
7. When the last week's 7 days elapse, the app returns to `Ready`.
8. Launch-at-login checkbox (`SMAppService.mainApp`).
9. Quit item in the panel (no Dock icon, so no other way to quit).
10. Native **Liquid Glass** appearance (macOS 26 APIs). Target:
    **macOS 26 only**, no fallback.

## Stack & constraints

| Piece | Choice |
|---|---|
| UI | SwiftUI, `MenuBarExtra` with `.window` style |
| Target | macOS 26 (Tahoe) minimum |
| Glass | `.glassEffect()` / `GlassEffectContainer` |
| App type | `LSUIElement = true` (menu bar only, no Dock) |
| Persistence | `UserDefaults`, single Codable JSON blob |
| Login item | `SMAppService.mainApp` |
| Build | **SwiftPM + `build.sh`** (no Xcode.app on machine — CLT 26.6 + macOS 26 SDK only). Script: `swift build -c release` → assemble `Cadence.app` bundle (Info.plist, binary, icns via `iconutil`) → `codesign` ad-hoc. |

## Data model

```swift
struct Week: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
}

struct CycleConfig: Codable, Equatable {
    var weeks: [Week]          // 6...8; order = array index
    var rolloverWeekday: Int   // Calendar weekday number; default Monday
    var cycleStart: Date?      // midnight of Week 1's rollover day; nil = uninitialised
}
```

Single source of truth, persisted as JSON in `UserDefaults` on every
mutation. Defaults on first run: 6 weeks named `Week 1`…`Week 6`,
Monday rollover, `cycleStart = nil`.

## Week computation (pure function)

```
currentWeekIndex(config, today) -> Int?
    if config.cycleStart == nil            -> nil          // Ready
    days = calendar days from cycleStart to today (local tz)
    idx  = floor(days / 7)
    if idx < 0 or idx >= weeks.count       -> nil          // Ready (ended / pre-start)
    else                                   -> idx
```

- Menu bar title = `weeks[idx].name`, or `Ready` when nil.
- **Initialisation reverses it:** user picks current week `k` (1-based)
  and rollover weekday →
  `cycleStart = mostRecentRollover(today, weekday) − (k−1)·7 days`,
  normalised to local midnight. `mostRecentRollover` is **inclusive**:
  if today is the rollover weekday, it returns today's midnight.
- Pure and stateless w.r.t. time → no drift, sleep/wake safe, no tick
  counting.

### Refresh triggers

- Panel open (recompute on render).
- `NSCalendarDayChanged` notification.
- Backstop timer (hourly) — belt and braces for missed notifications.

### Documented edge cases (intended behavior)

- **Cycle ended (`Ready`) then user adds an 8th week** → index falls
  back in range → app shows that week. Cycle was extended; correct.
- **Removing the last week while it is current** → index out of range →
  `Ready`.
- **Timezone travel** → day math uses `Calendar.current`; boundary
  follows local timezone. Acceptable for a single-machine tool.

## UI

### Menu bar

Text only: `Ready` | `Week 3` | `Toolup Week`.

### Dropdown panel (Liquid Glass)

```
┌─────────────────────────────┐
│  Week 3            3 of 6   │  header: current name + position
│  ─────────────────────────  │
│  1  Week 1                  │  rows: index + inline TextField
│  2  Week 2                  │
│  3  Week 3          ● now   │  current row highlighted
│  4  Week 4                  │
│  5  Toolup Week             │
│  6  Week 6                  │
│  [ − ]                [ + ] │  clamp 6…8, disable at bounds
│  ─────────────────────────  │
│  Current week ▾  Rolls on ▾ │  set/re-set current week + weekday
│  ☐ Launch at login          │
│  Quit                       │
└─────────────────────────────┘
```

- **Ready state:** header swaps to a prominent call-to-action —
  "Pick current week and rollover day → Start".
- Rename: click row's text field, edit, commits on Enter/focus loss.
- All controls live; every change persists + recomputes immediately.

## Architecture

```
CadenceApp (@main, MenuBarExtra)
 ├── CycleStore  (ObservableObject: config + persistence + recompute triggers)
 │     └── CycleEngine (pure functions: currentWeekIndex, cycleStartFor)
 └── PanelView   (glass panel; subviews: HeaderView, WeekListView,
                  WeekRowView, SetupControls, FooterView)
```

- `CycleEngine` — pure, zero dependencies, unit-testable without UI.
- `CycleStore` — owns `CycleConfig`, saves on change, listens to
  day-change notifications, exposes `currentWeekName: String?`.
- Views — dumb, render from store.

## Error handling

- Corrupt/missing persisted JSON → fall back to defaults (fresh
  `Ready` state). Never crash on decode.
- `SMAppService` registration failure → checkbox reverts, no alert
  spam (log only).

## Testing

- **Unit (swift test):** `CycleEngine` — init back-computation,
  boundary days, ended-cycle → nil, add-week-revives-cycle, remove
  current → nil, weekday normalisation.
- **Manual smoke:** build via `build.sh`, launch, init flow, rename,
  add/remove clamps, quit/relaunch persistence, Ready round-trip.

## Out of scope (YAGNI)

Notifications, multiple cycles, iCloud/sync, calendar integration,
week reordering, macOS < 26 fallback, Dock icon, onboarding tour.

## Decisions log

| Decision | Choice | Why |
|---|---|---|
| Advance model | Auto by date | set-and-forget |
| Rollover | Fixed weekday (default Mon) | team weeks flip together |
| Init | Current week + weekday | works joining mid-cycle |
| OS | macOS 26 only | real Liquid Glass, no fake blur |
| Bar | Text only | cleanest glance |
| Name/home | Cadence, `~/tradify/cadence`, local git only | write-scope guard; relocatable later |
| Login item | Included | app useless if not running |
| Build | SwiftPM + bundle script | no Xcode.app installed |
