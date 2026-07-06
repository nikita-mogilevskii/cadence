# Cadence

macOS menu bar app showing which week of your team's work cycle it is.

- Menu bar shows the current week's name (`Week 3`, `Toolup Week`, ...)
  or `Ready` when no cycle is active.
- 6–8 week cycles, weeks renameable inline, auto-advance on a fixed
  weekday (default Monday). When the cycle ends it returns to `Ready`.
- Liquid Glass UI. macOS 26+ only.

## Build

No Xcode required — Command Line Tools with the macOS 26 SDK suffice.

```bash
./build.sh          # -> build/Cadence.app
open build/Cadence.app
```

Optional app icon (regenerates `build/AppIcon.icns`, picked up by build.sh):

```bash
swift scripts/makeicon.swift
iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
./build.sh
```

## Test

```bash
swift run CadenceTests
```

(`swift test` is a silent no-op on Command Line Tools-only machines — no
xctest host binary — so the suite is an executable swift-testing host.)

## Use

1. Click `Ready` in the menu bar.
2. Pick the week you are currently in and the weekday your weeks roll
   over on, press **Start cycle**.
3. Rename weeks inline; add/remove weeks (6–8) with the +/− buttons.
4. Tick **Launch at login** so it is always there.

State lives in `~/Library/Preferences` (UserDefaults, key `cycleConfig.v1`).

## Design docs

- Spec: `docs/superpowers/specs/2026-07-06-cadence-design.md`
- Plan: `docs/superpowers/plans/2026-07-06-cadence.md`
