<div align="center">

<img src="docs/assets/icon.png" width="128" alt="Cadence icon">

# Cadence

**Always know which week of the cycle it is — right in your menu bar.**

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-blue)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![License: MIT](https://img.shields.io/badge/License-MIT-green)
[![Release](https://img.shields.io/github/v/release/nikita-mogilevskii/cadence)](https://github.com/nikita-mogilevskii/cadence/releases/latest)

</div>

---

Teams that work in 6–8 week cycles keep asking the same question: *"wait, which week are we in?"* Cadence answers it at a glance — the current week's name lives in your menu bar and advances itself every rollover day.

```
‖ ◕ ≡     Toolup Week    ⌁ ⚙ 🔋      ← your menu bar, always current
```

## Features

- **Week name in the menu bar** — `Week 3`, `Toolup Week`, whatever you call it
- **Auto-advance** — weeks roll over on a fixed weekday (default Monday), computed from the calendar; survives sleep, restarts, and being quit for a month
- **6–8 week cycles** — add or remove weeks at the end of the cycle
- **Rename anything** — hover a week, hit the pencil, name it `Cooldown`, `Toolup Week`, `Ship It`
- **Ready state** — before you initialise (and after a cycle ends) the bar shows `Ready`; pick the week you're in and the rollover day, press *Start cycle*
- **Zero maintenance** — changes to the current week or rollover day apply instantly
- **Launch at login** — one checkbox
- **Liquid Glass UI** — native macOS 26 design, no Dock icon, no window clutter

## Install

### Download (easiest)

1. Grab `Cadence.app.zip` from the [latest release](https://github.com/nikita-mogilevskii/cadence/releases/latest)
2. Unzip and drag `Cadence.app` into `/Applications`
3. **First launch:** the app is ad-hoc signed (no Apple notarization), so macOS will warn you. Right-click `Cadence.app` → **Open** → **Open**. Or from a terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Cadence.app
   ```

Requires **macOS 26 (Tahoe)** or newer.

### Build from source

No Xcode needed — Command Line Tools with the macOS 26 SDK are enough:

```bash
git clone https://github.com/nikita-mogilevskii/cadence.git
cd cadence
./build.sh          # -> build/Cadence.app
open build/Cadence.app
```

## Use

1. Click **Ready** in the menu bar
2. Pick the week you're currently in and the weekday your weeks roll over on
3. Press **Start cycle** — done

From then on:

| Action | How |
|---|---|
| Rename a week | Hover the row → pencil → type → **Save** (Esc cancels) |
| Add / remove weeks | **+** / **−** under the list (clamped 6–8, end of cycle only) |
| Shift the current week | Change *Current week* — applies instantly |
| Change rollover day | Change *Rolls on* — applies instantly |
| Start over | When the cycle ends the bar returns to `Ready` |

State is stored in `UserDefaults` (`~/Library/Preferences`, key `cycleConfig.v1`).

## How it works

Cadence never counts ticks — it derives the current week purely from dates:

```
weekIndex = floor(days(cycleStart → today) / 7)
in range  → that week's name in the menu bar
outside   → Ready
```

Initialisation back-computes `cycleStart` from "we're in week *k* and weeks roll on *weekday*", so you can join mid-cycle without knowing when Week 1 began. Refresh happens on panel open, at midnight (`NSCalendarDayChanged`), and hourly as a backstop.

## Development

```bash
swift build                        # compile
swift run CadenceTests             # run the test suite (111 tests)
swift build --product CadenceCLI   # build just the CLI
./build.sh                         # assemble signed Cadence.app, link `cadence`
```

> **Why not `swift test`?** On machines with only Command Line Tools (no Xcode) there is no `xctest` host binary, so `swift test` silently runs zero tests. The suite is therefore an executable swift-testing host — `swift run CadenceTests`.

Architecture: `CadenceKit` library (models, pure `CycleEngine` date math, observable `CycleStore`) + thin SwiftUI `MenuBarExtra` executable. Design docs live in [`docs/superpowers/`](docs/superpowers/).

## Board (in development)

Cadence also tracks the branches you have in flight. A global git hook
registers every branch you check out — by hand, from a GUI client, or by an AI
agent — and an agent names it in two or three words. The task leaves the board
once its pull request is ready for review.

```bash
./build.sh              # also links `cadence` into ~/.local/bin
cadence install-hooks   # chains to your repo-local hooks, never replaces them
cadence task list
```

| Command | Does |
|---|---|
| `cadence task track` | Register the current branch (what the hook calls) |
| `cadence task name <name>` | Set the 2-3 word name — what agents are told to run |
| `cadence task list [--all] [--json]` | Show tasks |
| `cadence task rm [<id\|branch>]` | Remove a task |
| `cadence task pin [<id\|branch>] [--off]` | Keep a task visible once archived |
| `cadence note show\|set\|append <text>` | The scratchpad |
| `cadence uninstall-hooks` | Restore your previous `core.hooksPath` |

`main`, `master`, `develop`, a detached HEAD, and a repository with no commits
never create a task. Board state lives in
`~/Library/Application Support/Cadence/board.json`.

`install-hooks` sets the **global** `core.hooksPath`, so it affects every
repository on the machine. It refuses to overwrite an existing value unless
you pass `--force`, and saves the old one so `uninstall-hooks` can put it back.
The hooks chain to each repository's own hooks rather than replacing them, and
every one of them exits 0 no matter what — a hook must never fail a checkout.

The installed hooks embed an absolute path to the binary, which lives inside
`build/Cadence.app`. Moving or deleting the repository breaks that path; the
hooks then quietly do nothing, and checkouts are unaffected. Re-run
`./build.sh` and `cadence install-hooks` to repoint them.

The desktop widget and the board window are live. Turn the widget on from the
menu bar panel, and choose whether it sits behind your windows or on top of
them.

Pull request state is polled every three minutes, and on every push. A task
shows a `draft` badge while its pull request is a draft, and leaves the board
once that pull request is ready for review or merged. Renamed branches, deleted
branches, deleted repositories, and branches cut but never committed to are
archived automatically — `post-checkout` cannot see any of those, so the poll
reconciles against what git actually has.

`gh` must be installed and authenticated for pull request state. Without it the
board still tracks branches, and nothing archives on its own: absent data never
removes work. One unreachable repository never affects the others.

The widget also carries a two-sentence read on your work, generated once a day
and on demand from the refresh control. It runs `claude -p`, falling back to
`devin -p` when Claude's limit lands — which is how the day usually goes.
Neither installed means the previous read stays put; a stale read beats a blank
panel.

```bash
cadence nudge refresh        # ask now
cadence install-agent-hooks  # how to make agents name their own tasks
cadence task autoname        # name anything they missed
```

Task names come from three layers, because Claude Code has hooks and Devin has
only rules. A Claude Code `PostToolUse` hook catches branch creation and asks
the model to name the work; a Devin rule does the same by instruction; and
anything still unnamed after ten minutes is named by the app from the branch
and its recent commit subjects. `install-agent-hooks` prints what to add — it
does not edit your `settings.json`.

## License

[MIT](LICENSE) © 2026 Nikita Mogilevskii
