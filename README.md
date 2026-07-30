<div align="center">

<img src="docs/assets/icon.png" width="128" alt="Cadence icon">

# Cadence

**Which week of the cycle it is, and what you have in flight — without asking.**

![macOS 26+](https://img.shields.io/badge/macOS-26%2B-blue)
![Swift 6](https://img.shields.io/badge/Swift-6-orange)
![License: MIT](https://img.shields.io/badge/License-MIT-green)
[![Release](https://img.shields.io/github/v/release/nikita-mogilevskii/cadence)](https://github.com/nikita-mogilevskii/cadence/releases/latest)

</div>

---

Cadence is a menu bar app with two jobs.

**The cycle** answers *"wait, which week are we in?"* — the current week's name lives in your menu
bar and advances itself every rollover day.

```
‖ ◕ ≡     Toolup Week    ⌁ ⚙ 🔋      ← your menu bar, always current
```

**The board** answers *"what am I actually in the middle of?"* — a desktop widget listing the
branches you have open. Every branch you check out registers itself, AI agents name their own work,
and a task leaves the board once its pull request is ready for review.

```
┌──────────────────────────────┐
│  IN FLIGHT              2 ⧉  │
│  ▍Bulk Line Edit             │
│    frontend-platform · 2h    │
│  ▍Session Bridge      DRAFT  │
│    web-platform · TRA-91 · 1d│
│  ASSISTANT                ↻  │
│  TRA-5501 has sat four days  │
│  with no commits.            │
│  NOTES                       │
│  ┌────────────────────────┐  │
│  │ ping Dan re QA env     │  │
│  └────────────────────────┘  │
└──────────────────────────────┘
```

The coloured rail on each row is the state: accent for in progress, orange for a draft pull
request, green for shipped, grey for dormant. Reading down the left edge tells you where everything
stands without reading a word.

## Install

### Download

1. Grab `Cadence.app.zip` from the [latest release](https://github.com/nikita-mogilevskii/cadence/releases/latest)
2. Unzip and drag `Cadence.app` into `/Applications`
3. **First launch:** the app is ad-hoc signed (no Apple notarization), so macOS will warn you.
   Right-click `Cadence.app` → **Open** → **Open**. Or from a terminal:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Cadence.app
   ```

Requires **macOS 26 (Tahoe)** or newer.

### Build from source

No Xcode needed — Command Line Tools with the macOS 26 SDK are enough:

```bash
git clone https://github.com/nikita-mogilevskii/cadence.git
cd cadence
./build.sh          # -> build/Cadence.app, and links `cadence` into ~/.local/bin
open build/Cadence.app
```

---

# The cycle

1. Click **Ready** in the menu bar
2. Pick the week you're currently in and the weekday your weeks roll over on
3. Press **Start cycle**

| Action | How |
|---|---|
| Rename a week | Hover the row → pencil → type → **Save** (Esc cancels) |
| Add / remove weeks | **+** / **−** under the list (clamped 6–8, end of cycle only) |
| Shift the current week | Change *Current week* — applies instantly |
| Change rollover day | Change *Rolls on* — applies instantly |
| Start over | When the cycle ends the bar returns to `Ready` |

Cadence never counts ticks — it derives the current week purely from dates:

```
weekIndex = floor(days(cycleStart → today) / 7)
in range  → that week's name in the menu bar
outside   → Ready
```

Initialisation back-computes `cycleStart` from "we're in week *k* and weeks roll on *weekday*", so
you can join mid-cycle without knowing when Week 1 began. Refresh happens on panel open, at
midnight (`NSCalendarDayChanged`), and hourly as a backstop.

State lives in `UserDefaults` under `cycleConfig.v1`.

---

# The board

## Setting it up

Open the app and choose **Set up…** from the menu bar panel. The panel detects what's missing and
fixes each thing with a button:

| Step | What it buys | Required |
|---|---|---|
| **Command line tool** | Puts `cadence` on your PATH, which is how agents reach it | yes |
| **Git hooks** | Every branch you check out appears on the board, in any repository | yes |
| **Agent naming** | Claude and Devin name their own branches in two or three words | no |
| **Pull request state** | Finished work leaves the board on its own. Needs `gh` | no |
| **Assistant** | A daily read on what you have forgotten, from `claude` or `devin` | no |

Same thing from a terminal:

```bash
cadence setup          # show what's done and what isn't
cadence setup --fix    # do everything that can be automated
```

Two steps can't be automated, because they install tools that aren't Cadence's to install:

```bash
brew install gh && gh auth login    # pull request state
```

...and one thing Cadence deliberately won't touch — your `~/.claude/settings.json`. For a Claude
Code hook that fires the *moment* a branch is created, `cadence install-agent-hooks` prints a
snippet to paste into its `PostToolUse` array.

> **Why PATH matters.** `~/.local/bin` is not on the default macOS PATH. Without it the git hooks
> still work — they embed an absolute path — so the board fills up, but every agent running
> `cadence task name` gets *command not found* and nothing is ever named. The setup step checks
> reachability from a login shell, not just that the file exists.

## How a task moves

```
git checkout -b TRA-1234-bulk-line-edit
   │  post-checkout hook, < 50ms, can never fail a checkout
   ▼
●  Bulk Line Edit                    no pull request yet
   │  draft PR opened
   ▼
◐  Bulk Line Edit          DRAFT     still listed
   │  marked ready for review
   ▼
✓  archived — off the board
```

Draft pull requests deliberately **keep** the task listed. Opening a draft PR at the start of a
ticket is a common workflow, and treating any open PR as done would empty the board minutes after
filling it.

`main`, `master`, `develop`, a detached HEAD, and a repository with no commits never create a task.

Pull request state is polled every three minutes and on every push. Renamed branches, deleted
branches, deleted repositories, and branches cut but never committed to are archived automatically
— `post-checkout` can't see any of those, so the poll reconciles against what git actually has.

Without `gh` the board still tracks branches and nothing archives on its own: **absent data never
removes work.** One unreachable repository never affects the others.

## Task names

Three layers, because Claude Code has hooks and Devin has only rules:

| Layer | Mechanism |
|---|---|
| Claude Code | `PostToolUse` hook fires on branch creation and asks the model to name the work |
| Devin | A rule in `~/.claude/CLAUDE.md`, which Devin reads as always-on context |
| Backstop | Anything still unnamed after ten minutes is named by the app, from the branch and its recent commit subjects |

Until one of them lands, the row shows a name derived from the branch. That derivation keeps the
first two words and the **last** — `bulk-edit-table-cells` and `bulk-line-edit-virtualized` become
"Bulk Edit Cells" and "Bulk Line Virtualized", because branch specificity lives at the end and
naive truncation collapses exactly the pairs you need to tell apart.

## The assistant

The widget carries a two-sentence read on your work, generated once a day and on demand from the
`↻` control. It runs `claude -p`, falling back to `devin -p` when Claude's limit lands. Neither
installed means the previous read stays put — a stale read beats a blank panel.

## Commands

| Command | Does |
|---|---|
| `cadence setup [--fix]` | Show setup state, or do what can be automated |
| `cadence task track [--quiet]` | Register the current branch (what the hook calls) |
| `cadence task name [--branch <b>] <name>` | Set the 2–3 word name — what agents are told to run |
| `cadence task list [--all] [--json]` | Show tasks |
| `cadence task rm [<id\|branch>]` | Remove a task |
| `cadence task pin [<id\|branch>] [--off]` | Keep a task visible once archived |
| `cadence task autoname` | Name anything the agents missed |
| `cadence note show\|set\|append <text>` | The scratchpad |
| `cadence nudge refresh` | Ask the assistant now |
| `cadence sync` | Refresh pull request state for this branch |
| `cadence install-hooks [--force]` | Install the global git hooks |
| `cadence uninstall-hooks` | Remove them and restore your previous config |
| `cadence install-agent-hooks` | Print the Claude Code hook snippet |

Without `<id|branch>`, commands act on the branch checked out in the current directory.

Board state lives in `~/Library/Application Support/Cadence/board.json`. Widget position and
visibility live in `UserDefaults` under `widgetSettings.v1` — separate on purpose, so dragging the
panel never wakes the file watcher.

## About the git hooks

`install-hooks` sets the **global** `core.hooksPath`, so it affects every repository on the
machine. It refuses to overwrite an existing value unless you pass `--force`, and saves the old one
so `uninstall-hooks` can put it back.

The dispatchers **chain** to each repository's own hooks rather than replacing them, and every one
exits 0 no matter what — a hook must never fail a checkout.

> ⛔ The chain target is resolved from `git rev-parse --git-common-dir`, never from
> `git rev-parse --git-path hooks/<name>`. `--git-path` honours `core.hooksPath`, so under a global
> hooks directory it returns the dispatcher itself and the chaining `exec` recurses without bound —
> a fork bomb on every checkout in every repository. `HookScripts` in `CadenceKit` owns the
> templates so this is covered by tests rather than by review.

The installed hooks embed an absolute path to the binary inside `build/Cadence.app`. Moving or
deleting that breaks the path; the hooks then quietly do nothing and checkouts are unaffected.
Re-run `./build.sh` and `cadence install-hooks` to repoint them.

---

## Development

```bash
swift build                        # compile
swift run CadenceTests             # run the test suite (241 tests, 24 suites)
swift build --product CadenceCLI   # build just the CLI
./build.sh                         # assemble signed Cadence.app, link `cadence`
```

> **Why not `swift test`?** On machines with only Command Line Tools (no Xcode) there is no
> `xctest` host binary, so `swift test` silently runs zero tests. The suite is therefore an
> executable swift-testing host — `swift run CadenceTests`.

### Layout

| Target | Contains |
|---|---|
| `CadenceKit` | All the logic. Pure engines, persistence, probes — everything with a decision in it |
| `Cadence` | The SwiftUI app: menu bar panel, desktop widget, board window, setup panel |
| `CadenceCLI` | The `cadence` binary that hooks and agents call |

`CadenceKit` is organised by concern:

| Folder | Role |
|---|---|
| *(root)* | `CycleEngine` (pure date math), `CycleModels`, `CycleStore`, `LoginItem` |
| `Board/` | `BoardEngine` (pure rules), `BoardFile` (lock-guarded atomic JSON), `BoardWatcher`, `BoardStore`, `GitContext`, `HookScripts`, presentation helpers |
| `Sync/` | `PRWatcher`, `GitHubCLI`, `GitRepoProbe`, and the pure `BoardSync.apply` that folds probe results into the board |
| `Assist/` | `AssistantProvider` (claude → devin fallback), `NudgePrompt`, `NudgeService`, `ToolLocator` |
| `Setup/` | `SetupStatus`, `SetupService` — shared by the setup panel and the CLI |

**Anything with a branch in it goes in `CadenceKit`.** The app target is not linked into the test
host, so logic left in a view is logic nobody checks. Views hold layout only.

**No test spawns a subprocess.** `git`, `gh`, `claude` and `devin` all sit behind protocols and are
faked, so the suite runs on a plane.

The target is named `CadenceCLI` but ships as `cadence`, and lives in `Contents/Helpers/` rather
than `Contents/MacOS/`. APFS is case-insensitive, so `MacOS/cadence` and `MacOS/Cadence` are the
same file — copying the CLI there silently overwrites the app binary.

Design docs and implementation plans live in [`docs/superpowers/`](docs/superpowers/).

## License

[MIT](LICENSE) © 2026 Nikita Mogilevskii
