# Cadence Board — Phase 1 Implementation Plan

> **Status: shipped.** The checkboxes below are the plan as written, not
> outstanding work. Executing it changed five things: the `CadenceCLI` target
> declaration moved to task 8 (SwiftPM rejects a target with no source
> directory), `ticketKey` is a hand-scan because bare-slash regex literals are
> off in Swift 5 language mode, `BoardWatcher` fires on its own queue rather
> than hopping to main, the JSON coders are static, and — the important one —
> the task 10 hook dispatcher resolved its chain target with
> `git rev-parse --git-path`, which honours `core.hooksPath` and turned the
> chaining `exec` into a fork bomb on every checkout. See `HookScripts`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the headless half of the Cadence Board — a lock-guarded JSON board file, the pure engine that decides what belongs on it, and a `cadence` CLI plus git hook installer so that every branch checkout registers a task automatically.

**Architecture:** A new `Board/` folder inside the existing `CadenceKit` library holds Codable models, a pure `BoardEngine` (mirroring the existing `CycleEngine`), a `BoardFile` that owns lock-guarded atomic reads and writes, a `BoardWatcher` over the containing directory, and an observable `BoardStore`. A new `CadenceCLI` executable target consumes `CadenceKit` and provides the command surface the git hooks and AI agents call. No UI in this phase.

**Tech Stack:** Swift 6.2 toolchain in language mode v5, SwiftPM, Foundation, Darwin `flock`, `DispatchSource`, swift-testing via the `CadenceTests` executable host. No third-party dependencies — the package has none today and the CLI is small enough to hand-roll argument parsing.

**Spec:** [`docs/superpowers/specs/2026-07-29-cadence-board-design.md`](../specs/2026-07-29-cadence-board-design.md)

## Global Constraints

- Platform floor is **macOS 26**; Swift tools version **6.2**, every target in **language mode v5**. Match the existing `Package.swift`.
- **Zero third-party dependencies.** Do not add `swift-argument-parser` or any other package.
- Tests run with **`swift run CadenceTests`**, never `swift test` — a Command Line Tools machine has no `xctest` host and `swift test` silently runs zero tests.
- Test style is **swift-testing**: `@Suite("Name") struct XTests { @Test func camelCaseName() { #expect(...) } }`. Match `Tests/CadenceKitTests/CycleEngineTests.swift`.
- Model style matches `CycleModels.swift`: `public let id: UUID`, `public init(id: UUID = UUID(), ...)`, static constants on the type, terse trailing comments that explain *why*.
- `BoardEngine` must be **`public`** — unlike `CycleEngine`, it is consumed by the separate `CadenceCLI` module, which cannot use `@testable import`.
- **Nothing in this phase may block or slow a `git checkout`.** Every CLI path invoked from a hook must be non-networked, bounded, and exit non-zero only in ways the hook swallows.
- The existing `cycleConfig.v1` in `UserDefaults` is **not** touched, migrated, or read by any new code.
- No emoji anywhere in source, comments, commit messages, or CLI output.
- Commit after every task, using the message given in that task's final step.

---

## File Structure

**Created:**

| Path | Responsibility |
|---|---|
| `Sources/CadenceKit/Board/BoardModels.swift` | `PRState`, `BoardTask`, `Nudge`, `Board` — Codable, no behaviour |
| `Sources/CadenceKit/Board/BoardEngine.swift` | Pure decisions: branch parsing, naming, upsert, visibility, pruning |
| `Sources/CadenceKit/Board/BoardFile.swift` | Lock-guarded atomic read/write of `board.json` |
| `Sources/CadenceKit/Board/BoardWatcher.swift` | Debounced directory watch, fires a callback on change |
| `Sources/CadenceKit/Board/BoardStore.swift` | `ObservableObject` over `BoardFile` + `BoardWatcher`, mutation API |
| `Sources/CadenceKit/Board/GitContext.swift` | `GitProbing` protocol, `GitCLI` implementation, repo/branch detection |
| `Sources/CadenceCLI/main.swift` | Entry point, top-level command dispatch |
| `Sources/CadenceCLI/Arguments.swift` | Hand-rolled flag and positional parsing |
| `Sources/CadenceCLI/TaskCommands.swift` | `task track\|name\|list\|rm\|pin` |
| `Sources/CadenceCLI/NoteCommands.swift` | `note set\|append\|show`, `nudge set` |
| `Sources/CadenceCLI/HookCommands.swift` | `install-hooks`, `uninstall-hooks`, hook script templates |
| `Tests/CadenceKitTests/BoardModelsTests.swift` | Codable round trip, enum coding |
| `Tests/CadenceKitTests/BoardEngineTests.swift` | Every pure rule |
| `Tests/CadenceKitTests/BoardFileTests.swift` | Atomic write, corrupt recovery, lock serialisation |
| `Tests/CadenceKitTests/BoardWatcherTests.swift` | Fires on write, debounces |
| `Tests/CadenceKitTests/GitContextTests.swift` | Detection against a faked `GitProbing` |

**Modified:**

| Path | Change |
|---|---|
| `Package.swift:13-42` | Add the `CadenceCLI` executable target |
| `build.sh:7-23` | Build, embed, and symlink the `cadence` binary |

**Naming note:** the target is `CadenceCLI`, not `cadence`. macOS APFS is case-insensitive by default, so `Sources/cadence` would collide with `Sources/Cadence`. `build.sh` renames the produced binary to `cadence` when it installs it.

---

### Task 1: Board models and package wiring

**Files:**
- Create: `Sources/CadenceKit/Board/BoardModels.swift`
- Create: `Tests/CadenceKitTests/BoardModelsTests.swift`

The `CadenceCLI` target is wired up in Task 8, not here: SwiftPM fails the
whole package if a declared target has no source directory, so the target
declaration and its first source file must land in the same commit.

**Interfaces:**
- Consumes: nothing.
- Produces: `PRState` (enum, cases `none`/`draft(number:)`/`ready(number:)`/`merged(number:)`/`closed(number:)`), `BoardTask` (struct, fields listed below), `Nudge` (struct: `text: String`, `generatedAt: Date`, `provider: String`), `Board` (struct: `version: Int`, `tasks: [BoardTask]`, `scratchpad: String`, `nudge: Nudge?`, plus `static let empty: Board` and `static let currentVersion = 1`). Every later task depends on these exact names.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/BoardModelsTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardModels")
struct BoardModelsTests {

    func sampleTask(prState: PRState = .none) -> BoardTask {
        BoardTask(branch: "TRA-1234-widget-dashboard",
                  repoKey: "/Users/dev/tradify/cadence/.git",
                  repoLabel: "cadence",
                  repoPath: "/Users/dev/tradify/cadence",
                  ticket: "TRA-1234",
                  createdAt: Date(timeIntervalSince1970: 1_000_000),
                  lastSeenAt: Date(timeIntervalSince1970: 1_000_500),
                  prState: prState)
    }

    @Test func taskRoundTripsThroughCodable() throws {
        let original = sampleTask()
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(BoardTask.self, from: data)
        #expect(decoded == original)
    }

    @Test func prStateRoundTripsEveryCase() throws {
        let cases: [PRState] = [.none, .draft(number: 7), .ready(number: 8),
                                .merged(number: 9), .closed(number: 10)]
        for state in cases {
            let data = try JSONEncoder().encode(sampleTask(prState: state))
            let decoded = try JSONDecoder().decode(BoardTask.self, from: data)
            #expect(decoded.prState == state)
        }
    }

    @Test func boardRoundTripsWithNudgeAndScratchpad() throws {
        var board = Board.empty
        board.tasks = [sampleTask()]
        board.scratchpad = "ping Dan re QA env"
        board.nudge = Nudge(text: "Two sentences.",
                            generatedAt: Date(timeIntervalSince1970: 2_000_000),
                            provider: "claude")
        let data = try JSONEncoder().encode(board)
        let decoded = try JSONDecoder().decode(Board.self, from: data)
        #expect(decoded == board)
    }

    @Test func emptyBoardCarriesCurrentVersion() {
        #expect(Board.empty.version == Board.currentVersion)
        #expect(Board.empty.tasks.isEmpty)
        #expect(Board.empty.scratchpad.isEmpty)
        #expect(Board.empty.nudge == nil)
    }

    @Test func newTaskDefaultsAreUnnamedActiveUnpinned() {
        let task = sampleTask()
        #expect(task.name == nil)
        #expect(task.archivedAt == nil)
        #expect(task.archiveReason == nil)
        #expect(task.pinned == false)
        #expect(task.prCheckedAt == nil)
        #expect(task.commitCount == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'BoardTask' in scope`.

- [ ] **Step 3: Write the models**

Create `Sources/CadenceKit/Board/BoardModels.swift`:

```swift
import Foundation

/// State of the pull request for a task's branch. `.none` means no PR exists yet.
public enum PRState: Codable, Equatable, Sendable {
    case none
    case draft(number: Int)
    case ready(number: Int)
    case merged(number: Int)
    case closed(number: Int)

    /// PR number, when a PR exists.
    public var number: Int? {
        switch self {
        case .none: return nil
        case .draft(let n), .ready(let n), .merged(let n), .closed(let n): return n
        }
    }
}

public struct BoardTask: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String?        // AI-supplied, 2-3 words; nil until named
    public var branch: String
    public var repoKey: String      // git common dir - stable across worktrees
    public var repoLabel: String    // display name, e.g. "cadence"
    public var repoPath: String     // last-seen worktree path, used as `gh` cwd
    public var ticket: String?      // e.g. TRA-1234, parsed from the branch
    public var createdAt: Date
    public var lastSeenAt: Date     // touched on every checkout of this branch
    public var prState: PRState
    public var prCheckedAt: Date?
    public var archivedAt: Date?    // set on ready/merged/closed; hidden, not deleted
    public var archiveReason: String?
    public var pinned: Bool         // stays visible even once archived
    public var commitCount: Int?    // commits ahead of base; nil = not measured yet

    public init(id: UUID = UUID(),
                name: String? = nil,
                branch: String,
                repoKey: String,
                repoLabel: String,
                repoPath: String,
                ticket: String? = nil,
                createdAt: Date,
                lastSeenAt: Date,
                prState: PRState = .none,
                prCheckedAt: Date? = nil,
                archivedAt: Date? = nil,
                archiveReason: String? = nil,
                pinned: Bool = false,
                commitCount: Int? = nil) {
        self.id = id
        self.name = name
        self.branch = branch
        self.repoKey = repoKey
        self.repoLabel = repoLabel
        self.repoPath = repoPath
        self.ticket = ticket
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.prState = prState
        self.prCheckedAt = prCheckedAt
        self.archivedAt = archivedAt
        self.archiveReason = archiveReason
        self.pinned = pinned
        self.commitCount = commitCount
    }
}

public struct Nudge: Codable, Equatable, Sendable {
    public var text: String
    public var generatedAt: Date
    public var provider: String     // "claude" or "devin"

    public init(text: String, generatedAt: Date, provider: String) {
        self.text = text
        self.generatedAt = generatedAt
        self.provider = provider
    }
}

public struct Board: Codable, Equatable, Sendable {
    public var version: Int
    public var tasks: [BoardTask]
    public var scratchpad: String
    public var nudge: Nudge?

    public static let currentVersion = 1

    public init(version: Int = Board.currentVersion,
                tasks: [BoardTask] = [],
                scratchpad: String = "",
                nudge: Nudge? = nil) {
        self.version = version
        self.tasks = tasks
        self.scratchpad = scratchpad
        self.nudge = nudge
    }

    public static let empty = Board()
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 6 tests in the `BoardModels` suite, plus the 25 existing cycle tests — 31 in 4 suites.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardModels.swift Tests/CadenceKitTests/BoardModelsTests.swift
git commit -m "feat: board data model"
```

---

### Task 2: BoardEngine — branch parsing and naming

**Files:**
- Create: `Sources/CadenceKit/Board/BoardEngine.swift`
- Create: `Tests/CadenceKitTests/BoardEngineTests.swift`

**Interfaces:**
- Consumes: `BoardTask`, `Board` from Task 1.
- Produces: `BoardEngine.ignoredBranches: Set<String>`, `BoardEngine.isTrackable(branch:) -> Bool`, `BoardEngine.ticketKey(fromBranch:) -> String?`, `BoardEngine.provisionalName(fromBranch:) -> String`. Task 1's `BoardTask.displayName` and Task 8's `task track` both call these.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/BoardEngineTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardEngine.branches")
struct BoardEngineBranchTests {

    // MARK: isTrackable

    @Test func defaultBranchesAreNotTracked() {
        #expect(BoardEngine.isTrackable(branch: "main") == false)
        #expect(BoardEngine.isTrackable(branch: "master") == false)
        #expect(BoardEngine.isTrackable(branch: "develop") == false)
        #expect(BoardEngine.isTrackable(branch: "HEAD") == false)
    }

    @Test func emptyOrWhitespaceBranchIsNotTracked() {
        #expect(BoardEngine.isTrackable(branch: "") == false)
        #expect(BoardEngine.isTrackable(branch: "   ") == false)
    }

    @Test func featureBranchesAreTracked() {
        #expect(BoardEngine.isTrackable(branch: "TRA-1234-widget-dashboard"))
        #expect(BoardEngine.isTrackable(branch: "feature/board-widget"))
    }

    // MARK: ticketKey

    @Test func ticketKeyIsExtractedAndUppercased() {
        #expect(BoardEngine.ticketKey(fromBranch: "TRA-1234-widget") == "TRA-1234")
        #expect(BoardEngine.ticketKey(fromBranch: "tra-5501-fix") == "TRA-5501")
    }

    @Test func ticketKeyIsFoundMidPath() {
        #expect(BoardEngine.ticketKey(fromBranch: "feature/TRA-5501/session-bridge") == "TRA-5501")
    }

    @Test func branchWithoutTicketHasNoKey() {
        #expect(BoardEngine.ticketKey(fromBranch: "feature/board-widget") == nil)
        #expect(BoardEngine.ticketKey(fromBranch: "hotfix") == nil)
    }

    @Test func firstTicketKeyWinsWhenSeveralPresent() {
        #expect(BoardEngine.ticketKey(fromBranch: "TRA-1-and-TRA-2") == "TRA-1")
    }

    // MARK: provisionalName

    @Test func provisionalNameStripsTicketAndTitleCases() {
        #expect(BoardEngine.provisionalName(fromBranch: "TRA-1234-widget-dashboard") == "Widget Dashboard")
    }

    @Test func provisionalNameUsesLastPathSegment() {
        #expect(BoardEngine.provisionalName(fromBranch: "feature/board-widget") == "Board Widget")
    }

    @Test func provisionalNameKeepsTheLastWordWhenTruncating() {
        // Specificity in a branch name lives at the end, so the tail survives.
        #expect(BoardEngine.provisionalName(fromBranch: "TRA-9-one-two-three-four") == "One Two Four")
    }

    @Test func agentBranchesForOneTicketStayDistinguishable() {
        // The real failure this rule exists for: two agents, one ticket, two
        // branches. Naive first-three truncation yields "Bulk Edit Table" and
        // "Bulk Line Edit", which are useless side by side.
        let first = BoardEngine.provisionalName(fromBranch: "bulk-edit-table-cells")
        let second = BoardEngine.provisionalName(fromBranch: "devin/bulk-line-edit-virtualized")
        #expect(first == "Bulk Edit Cells")
        #expect(second == "Bulk Line Virtualized")
        #expect(first != second)
    }

    @Test func provisionalNameHandlesUnderscoresAndDots() {
        #expect(BoardEngine.provisionalName(fromBranch: "fix_session_bridge") == "Fix Session Bridge")
    }

    @Test func provisionalNameFallsBackToBranchWhenNothingLeft() {
        #expect(BoardEngine.provisionalName(fromBranch: "TRA-1234") == "TRA-1234")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `type 'BoardEngine' has no member 'isTrackable'`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/BoardEngine.swift`:

```swift
import Foundation

/// Pure decisions about what belongs on the board. No state, no side effects.
/// Public because CadenceCLI is a separate module and cannot use @testable.
public enum BoardEngine {

    /// Branches that never produce a task — long-lived integration branches
    /// and the detached-HEAD sentinel git reports.
    public static let ignoredBranches: Set<String> = ["main", "master", "develop", "HEAD"]

    public static func isTrackable(branch: String) -> Bool {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !ignoredBranches.contains(trimmed)
    }

    /// First Jira-style key in the branch, uppercased. nil when there is none.
    ///
    /// Hand-scanned rather than regex: bare-slash regex literals are off in
    /// Swift 5 language mode, and the typed-capture alternatives are noisier
    /// than the scan itself.
    public static func ticketKey(fromBranch branch: String) -> String? {
        let parts = branch.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for (index, part) in parts.enumerated() {
            // A key is a letters-only chunk followed by a digits-only chunk,
            // which is how TRA-1234 survives splitting on the hyphen.
            guard part.allSatisfy(\.isLetter), index + 1 < parts.count else { continue }
            let next = parts[index + 1]
            guard next.allSatisfy(\.isNumber) else { continue }
            return "\(part.uppercased())-\(next)"
        }
        return nil
    }

    /// Human-ish name derived from the branch, used until an agent supplies one.
    /// Strips the leading path segments and the ticket key, then title-cases.
    ///
    /// Three words or fewer: all of them. More than three: the first two and the
    /// LAST. Branch specificity lives at the end, so plain truncation collapses
    /// exactly the branches that most need telling apart - two agents working one
    /// ticket produce names like `bulk-edit-table-cells` and
    /// `bulk-line-edit-virtualized`, whose first three words are near-identical.
    public static func provisionalName(fromBranch branch: String) -> String {
        let lastSegment = branch.split(separator: "/").last.map(String.init) ?? branch
        var remainder = lastSegment
        if let key = ticketKey(fromBranch: lastSegment) {
            remainder = lastSegment.replacingOccurrences(of: key, with: "",
                                                        options: [.caseInsensitive])
        }
        let all = remainder
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        guard !all.isEmpty else { return branch }
        let words = all.count <= 3 ? all : [all[0], all[1], all[all.count - 1]]
        return words.joined(separator: " ")
    }
}

public extension BoardTask {
    /// Name shown until an agent supplies one. Lives here rather than in
    /// BoardModels so the model stays behaviour-free.
    var displayName: String {
        name ?? BoardEngine.provisionalName(fromBranch: branch)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 12 tests in the `BoardEngine.branches` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardEngine.swift Tests/CadenceKitTests/BoardEngineTests.swift
git commit -m "feat: branch parsing and provisional naming"
```

---

### Task 3: BoardEngine — task collection rules

**Files:**
- Modify: `Sources/CadenceKit/Board/BoardEngine.swift`
- Modify: `Tests/CadenceKitTests/BoardEngineTests.swift`

**Interfaces:**
- Consumes: everything from Tasks 1 and 2.
- Produces: `BoardEngine.archiveRevivalWindow`, `BoardEngine.pruneAge`, `BoardEngine.abandonedAge`, `BoardEngine.isVisible(_:) -> Bool`, `BoardEngine.track(branch:repoKey:repoLabel:repoPath:in:now:) -> [BoardTask]`, `BoardEngine.apply(prState:to:now:) -> BoardTask`, `BoardEngine.reconcile(_:repoKey:existingBranches:repoExists:now:) -> [BoardTask]`, `BoardEngine.prune(_:now:) -> [BoardTask]`. Task 8 (`task track`) and Phase 3's `PRWatcher` both call these.

- [ ] **Step 1: Write the failing test**

Append to `Tests/CadenceKitTests/BoardEngineTests.swift`:

```swift
@Suite("BoardEngine.tasks")
struct BoardEngineTaskTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func later(_ days: Double) -> Date { t0.addingTimeInterval(days * 86_400) }

    func task(branch: String = "TRA-1-alpha",
              repoKey: String = "/repo/.git",
              prState: PRState = .none,
              archivedAt: Date? = nil,
              pinned: Bool = false) -> BoardTask {
        BoardTask(branch: branch, repoKey: repoKey, repoLabel: "repo",
                  repoPath: "/repo", createdAt: t0, lastSeenAt: t0,
                  prState: prState, archivedAt: archivedAt, pinned: pinned)
    }

    // MARK: isVisible

    @Test func activeTaskIsVisible() {
        #expect(BoardEngine.isVisible(task()))
    }

    @Test func archivedTaskIsHidden() {
        #expect(BoardEngine.isVisible(task(archivedAt: later(1))) == false)
    }

    @Test func pinnedArchivedTaskStaysVisible() {
        #expect(BoardEngine.isVisible(task(archivedAt: later(1), pinned: true)))
    }

    // MARK: track

    @Test func trackCreatesTaskWithParsedTicketAndProvisionalName() {
        let result = BoardEngine.track(branch: "TRA-1234-widget-dashboard",
                                       repoKey: "/repo/.git", repoLabel: "repo",
                                       repoPath: "/repo", in: [], now: t0)
        #expect(result.count == 1)
        #expect(result[0].ticket == "TRA-1234")
        #expect(result[0].name == nil)
        #expect(result[0].displayName == "Widget Dashboard")
    }

    @Test func trackIgnoresDefaultBranches() {
        let result = BoardEngine.track(branch: "main", repoKey: "/repo/.git",
                                       repoLabel: "repo", repoPath: "/repo",
                                       in: [], now: t0)
        #expect(result.isEmpty)
    }

    @Test func trackTouchesLastSeenInsteadOfDuplicating() {
        let existing = [task(branch: "TRA-1-alpha")]
        let result = BoardEngine.track(branch: "TRA-1-alpha", repoKey: "/repo/.git",
                                       repoLabel: "repo", repoPath: "/repo",
                                       in: existing, now: later(2))
        #expect(result.count == 1)
        #expect(result[0].lastSeenAt == later(2))
        #expect(result[0].createdAt == t0)
        #expect(result[0].id == existing[0].id)
    }

    @Test func sameBranchInDifferentReposAreDistinctTasks() {
        let existing = [task(branch: "TRA-1-alpha", repoKey: "/a/.git")]
        let result = BoardEngine.track(branch: "TRA-1-alpha", repoKey: "/b/.git",
                                       repoLabel: "b", repoPath: "/b",
                                       in: existing, now: t0)
        #expect(result.count == 2)
    }

    @Test func trackUpdatesRepoPathForWorktreeMoves() {
        let existing = [task(branch: "TRA-1-alpha", repoKey: "/repo/.git")]
        let result = BoardEngine.track(branch: "TRA-1-alpha", repoKey: "/repo/.git",
                                       repoLabel: "repo", repoPath: "/repo/wt-alpha",
                                       in: existing, now: later(1))
        #expect(result.count == 1)
        #expect(result[0].repoPath == "/repo/wt-alpha")
    }

    // MARK: apply(prState:)

    @Test func readyPRArchivesTheTask() {
        let result = BoardEngine.apply(prState: .ready(number: 5), to: task(), now: later(1))
        #expect(result.archivedAt == later(1))
        #expect(result.prCheckedAt == later(1))
    }

    @Test func mergedPRArchivesTheTask() {
        let result = BoardEngine.apply(prState: .merged(number: 5), to: task(), now: later(1))
        #expect(result.archivedAt == later(1))
    }

    @Test func draftPRLeavesTaskVisible() {
        let result = BoardEngine.apply(prState: .draft(number: 5), to: task(), now: later(1))
        #expect(result.archivedAt == nil)
        #expect(BoardEngine.isVisible(result))
    }

    @Test func closedPRArchivesTheTask() {
        // A closed PR nearly always means abandoned or superseded work.
        let result = BoardEngine.apply(prState: .closed(number: 5), to: task(), now: later(1))
        #expect(result.archivedAt == later(1))
        #expect(result.archiveReason == "pr closed")
    }

    @Test func reopenedPRBringsTheTaskBack() {
        // Reopening surfaces as draft or ready on the next poll, which is the
        // path back onto the board.
        let archived = task(prState: .closed(number: 5), archivedAt: later(1))
        let result = BoardEngine.apply(prState: .draft(number: 5), to: archived, now: later(2))
        #expect(result.archivedAt == nil)
        #expect(BoardEngine.isVisible(result))
    }

    @Test func archivingPreservesExistingArchiveTimestamp() {
        let archived = task(prState: .ready(number: 5), archivedAt: later(1))
        let result = BoardEngine.apply(prState: .ready(number: 5), to: archived, now: later(3))
        #expect(result.archivedAt == later(1))
    }

    // MARK: prune

    @Test func recentlyArchivedTasksSurvivePruning() {
        let tasks = [task(archivedAt: later(1))]
        #expect(BoardEngine.prune(tasks, now: later(10)).count == 1)
    }

    @Test func longArchivedTasksArePruned() {
        let tasks = [task(archivedAt: later(1))]
        #expect(BoardEngine.prune(tasks, now: later(40)).isEmpty)
    }

    @Test func pinnedTasksAreNeverPruned() {
        let tasks = [task(archivedAt: later(1), pinned: true)]
        #expect(BoardEngine.prune(tasks, now: later(400)).count == 1)
    }

    @Test func activeTasksAreNeverPruned() {
        #expect(BoardEngine.prune([task()], now: later(400)).count == 1)
    }

    // MARK: reconcile

    func reconciled(_ tasks: [BoardTask],
                    branches: Set<String>,
                    repoExists: Bool = true,
                    now: Date) -> [BoardTask] {
        BoardEngine.reconcile(tasks, repoKey: "/repo/.git", existingBranches: branches,
                              repoExists: repoExists, now: now)
    }

    @Test func renamedBranchIsArchived() {
        // `git branch -m` fires no hook, so the old name simply stops existing.
        let result = reconciled([task(branch: "radix-dialog-migration")],
                                branches: ["feature/TRA-15002-radix-dialog-migration"],
                                now: later(1))
        #expect(result[0].archiveReason == "branch gone")
        #expect(BoardEngine.isVisible(result[0]) == false)
    }

    @Test func deletedBranchIsArchived() {
        let result = reconciled([task(branch: "TRA-1-alpha")], branches: [], now: later(1))
        #expect(result[0].archiveReason == "branch gone")
    }

    @Test func survivingBranchIsUntouched() {
        let result = reconciled([task(branch: "TRA-1-alpha")],
                                branches: ["TRA-1-alpha", "main"], now: later(1))
        #expect(result[0].archivedAt == nil)
    }

    @Test func missingRepositoryArchivesImmediately() {
        let result = reconciled([task(branch: "TRA-1-alpha")], branches: [],
                                repoExists: false, now: later(1))
        #expect(result[0].archiveReason == "repo gone")
    }

    @Test func branchWithNoCommitsIsAbandonedAfterThreeDays() {
        var stale = task(branch: "feature/flag-cleanup-invoicing")
        stale.commitCount = 0
        let result = reconciled([stale], branches: ["feature/flag-cleanup-invoicing"],
                                now: later(4))
        #expect(result[0].archiveReason == "abandoned")
    }

    @Test func branchWithNoCommitsSurvivesTheFirstThreeDays() {
        var fresh = task(branch: "feature/flag-cleanup-invoicing")
        fresh.commitCount = 0
        let result = reconciled([fresh], branches: ["feature/flag-cleanup-invoicing"],
                                now: later(2))
        #expect(result[0].archivedAt == nil)
    }

    @Test func branchWithCommitsIsNeverAbandoned() {
        var busy = task(branch: "TRA-1-alpha")
        busy.commitCount = 3
        let result = reconciled([busy], branches: ["TRA-1-alpha"], now: later(90))
        #expect(result[0].archivedAt == nil)
    }

    @Test func unmeasuredCommitCountIsNotTreatedAsAbandoned() {
        // nil means "not measured yet", which must never be read as zero.
        let result = reconciled([task(branch: "TRA-1-alpha")],
                                branches: ["TRA-1-alpha"], now: later(90))
        #expect(result[0].archivedAt == nil)
    }

    @Test func reconcileIgnoresOtherRepositories() {
        let other = task(branch: "TRA-1-alpha", repoKey: "/elsewhere/.git")
        let result = reconciled([other], branches: [], repoExists: false, now: later(1))
        #expect(result[0].archivedAt == nil)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `type 'BoardEngine' has no member 'isVisible'`.

- [ ] **Step 3: Write the implementation**

Append to `Sources/CadenceKit/Board/BoardEngine.swift`, inside the `BoardEngine` enum:

```swift
    /// How long an archived task keeps being polled, so a PR closed without
    /// merging can revive it.
    public static let archiveRevivalWindow: TimeInterval = 7 * 86_400
    /// How long an archived task is kept before removal.
    public static let pruneAge: TimeInterval = 30 * 86_400
    /// A branch with no commits, untouched this long, is treated as abandoned.
    public static let abandonedAge: TimeInterval = 3 * 86_400

    public static func isVisible(_ task: BoardTask) -> Bool {
        task.archivedAt == nil || task.pinned
    }

    /// Registers a checkout. Upserts on (repoKey, branch): an existing task is
    /// touched, never duplicated, and its repoPath follows the worktree it was
    /// last seen in.
    public static func track(branch: String,
                             repoKey: String,
                             repoLabel: String,
                             repoPath: String,
                             in tasks: [BoardTask],
                             now: Date) -> [BoardTask] {
        guard isTrackable(branch: branch) else { return tasks }
        var updated = tasks
        if let index = updated.firstIndex(where: { $0.repoKey == repoKey && $0.branch == branch }) {
            updated[index].lastSeenAt = now
            updated[index].repoPath = repoPath
            updated[index].repoLabel = repoLabel
            return updated
        }
        updated.append(BoardTask(branch: branch,
                                 repoKey: repoKey,
                                 repoLabel: repoLabel,
                                 repoPath: repoPath,
                                 ticket: ticketKey(fromBranch: branch),
                                 createdAt: now,
                                 lastSeenAt: now))
        return updated
    }

    /// Folds an observed PR state into a task. Ready and merged archive it;
    /// none, draft, and closed clear the archive so the task returns.
    public static func apply(prState: PRState, to task: BoardTask, now: Date) -> BoardTask {
        var updated = task
        updated.prState = prState
        updated.prCheckedAt = now
        switch prState {
        case .ready, .merged, .closed:
            // Keep the original timestamp so the revival window is measured
            // from when the task first left the board, not from the last poll.
            if updated.archivedAt == nil {
                updated.archivedAt = now
                updated.archiveReason = archiveReason(for: prState)
            }
        case .none, .draft:
            updated.archivedAt = nil
            updated.archiveReason = nil
        }
        return updated
    }

    private static func archiveReason(for prState: PRState) -> String {
        switch prState {
        case .ready: return "pr ready"
        case .merged: return "pr merged"
        default: return "pr closed"
        }
    }

    /// Archives what the hooks cannot see.
    ///
    /// post-checkout fires on checkout only. A `git branch -m`, a `git branch
    /// -d`, or a deleted repository leaves a task with no path off the board,
    /// and a branch cut but never committed to is permanent litter. This runs
    /// per repo on every poll.
    ///
    /// - Parameters:
    ///   - existingBranches: every local branch name in the repo, from
    ///     `for-each-ref refs/heads/`.
    ///   - repoExists: whether repoKey is still on disk.
    public static func reconcile(_ tasks: [BoardTask],
                                 repoKey: String,
                                 existingBranches: Set<String>,
                                 repoExists: Bool,
                                 now: Date) -> [BoardTask] {
        tasks.map { task in
            guard task.repoKey == repoKey, task.archivedAt == nil else { return task }
            var updated = task
            if !repoExists {
                updated.archivedAt = now
                updated.archiveReason = "repo gone"
            } else if !existingBranches.contains(task.branch) {
                updated.archivedAt = now
                updated.archiveReason = "branch gone"
            } else if task.commitCount == 0,
                      now.timeIntervalSince(task.lastSeenAt) > abandonedAge {
                updated.archivedAt = now
                updated.archiveReason = "abandoned"
            }
            return updated
        }
    }

    /// Drops archived, unpinned tasks older than `pruneAge`.
    public static func prune(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { task in
            guard let archivedAt = task.archivedAt, !task.pinned else { return true }
            return now.timeIntervalSince(archivedAt) < pruneAge
        }
    }
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, all `BoardEngine.tasks` tests green.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardEngine.swift Tests/CadenceKitTests/BoardEngineTests.swift
git commit -m "feat: task upsert, PR state folding, archive and prune rules"
```

---

### Task 4: BoardFile — lock-guarded atomic persistence

**Files:**
- Create: `Sources/CadenceKit/Board/BoardFile.swift`
- Create: `Tests/CadenceKitTests/BoardFileTests.swift`

**Interfaces:**
- Consumes: `Board` from Task 1.
- Produces: `BoardFile` struct with `init(directory:)`, `static func defaultDirectory() -> URL`, `var boardURL: URL`, `var lockURL: URL`, `func read() -> Board`, `func write(_:) throws`, `@discardableResult func mutate(_ body: (inout Board) -> Void) throws -> Board`. Tasks 6, 8, 9, 10 all go through `mutate`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/BoardFileTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardFile")
struct BoardFileTests {

    /// Each test gets its own directory so they can run concurrently.
    func makeFile() throws -> BoardFile {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return BoardFile(directory: dir)
    }

    func sampleTask() -> BoardTask {
        BoardTask(branch: "TRA-1-alpha", repoKey: "/repo/.git", repoLabel: "repo",
                  repoPath: "/repo", createdAt: Date(timeIntervalSince1970: 1),
                  lastSeenAt: Date(timeIntervalSince1970: 1))
    }

    @Test func readingAbsentFileYieldsEmptyBoard() throws {
        let file = try makeFile()
        #expect(file.read() == Board.empty)
    }

    @Test func writeThenReadRoundTrips() throws {
        let file = try makeFile()
        var board = Board.empty
        board.tasks = [sampleTask()]
        board.scratchpad = "note"
        try file.write(board)
        #expect(file.read() == board)
    }

    @Test func corruptJSONYieldsEmptyBoardWithoutThrowing() throws {
        let file = try makeFile()
        try Data("{ not json".utf8).write(to: file.boardURL)
        #expect(file.read() == Board.empty)
    }

    @Test func mutateAppliesAndPersists() throws {
        let file = try makeFile()
        let result = try file.mutate { $0.scratchpad = "ping Dan" }
        #expect(result.scratchpad == "ping Dan")
        #expect(file.read().scratchpad == "ping Dan")
    }

    @Test func mutateSeesPreviousMutation() throws {
        let file = try makeFile()
        try file.mutate { $0.tasks = [sampleTask()] }
        let result = try file.mutate { $0.scratchpad = "second" }
        #expect(result.tasks.count == 1)
        #expect(result.scratchpad == "second")
    }

    @Test func writeIsAtomicAndLeavesNoStrayFiles() throws {
        let file = try makeFile()
        try file.write(Board.empty)
        let names = try FileManager.default
            .contentsOfDirectory(atPath: file.directory.path)
            .filter { $0 != "board.json" && $0 != "board.lock" }
        #expect(names.isEmpty)
    }

    @Test func concurrentMutationsAreAllApplied() async throws {
        let file = try makeFile()
        try file.write(Board.empty)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    try? file.mutate { board in
                        var task = self.sampleTask()
                        task.branch = "branch-\(index)"
                        board.tasks.append(task)
                    }
                }
            }
        }
        #expect(file.read().tasks.count == 20)
    }

    @Test func defaultDirectoryIsUnderApplicationSupport() {
        let path = BoardFile.defaultDirectory().path
        #expect(path.hasSuffix("/Application Support/Cadence"))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'BoardFile' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/BoardFile.swift`:

```swift
import Foundation

/// Owns board.json. Every write is lock-guarded and atomic, because the app,
/// the CLI, and concurrent git hooks are separate processes writing one file.
public struct BoardFile: Sendable {

    public enum BoardFileError: Error {
        case lockTimedOut
    }

    public let directory: URL

    public var boardURL: URL { directory.appendingPathComponent("board.json") }
    public var lockURL: URL { directory.appendingPathComponent("board.lock") }

    /// A checkout must never stall on a stuck lock.
    private static let lockTimeout: TimeInterval = 2.0
    private static let lockRetryInterval: TimeInterval = 0.01

    public init(directory: URL = BoardFile.defaultDirectory()) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Cadence")
    }

    /// Never throws: a missing or corrupt file is indistinguishable from an
    /// empty board as far as the UI is concerned, and losing the widget is a
    /// worse outcome than losing a stale task list.
    public func read() -> Board {
        guard let data = try? Data(contentsOf: boardURL),
              let board = try? decoder.decode(Board.self, from: data) else {
            return .empty
        }
        return board
    }

    public func write(_ board: Board) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(board)
        // .atomic writes a temp file in the same directory and renames it, so a
        // concurrent reader sees either the old file or the new one, never a
        // half-written one.
        try data.write(to: boardURL, options: .atomic)
    }

    /// Lock-guarded read-modify-write. This is the only safe way to change the
    /// board from a process that is not the app.
    @discardableResult
    public func mutate(_ body: (inout Board) -> Void) throws -> Board {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = try acquireLock()
        defer {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
        var board = read()
        body(&board)
        board.version = Board.currentVersion
        try write(board)
        return board
    }

    private func acquireLock() throws -> Int32 {
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw BoardFileError.lockTimedOut }
        let deadline = Date().addingTimeInterval(Self.lockTimeout)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < deadline else {
                close(descriptor)
                throw BoardFileError.lockTimedOut
            }
            Thread.sleep(forTimeInterval: Self.lockRetryInterval)
        }
        return descriptor
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
```

Note that `read()` and `write(_:)` refer to these as `Self.decoder` and
`Self.encoder`. They are static so a hook invocation does not rebuild a coder
on every call — the post-checkout budget is small enough to care.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 8 tests in the `BoardFile` suite. `concurrentMutationsAreAllApplied` is the one that proves the lock works — if it reports fewer than 20 tasks, writers are clobbering each other.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardFile.swift Tests/CadenceKitTests/BoardFileTests.swift
git commit -m "feat: lock-guarded atomic board persistence"
```

---

### Task 5: BoardWatcher — debounced directory watch

**Files:**
- Create: `Sources/CadenceKit/Board/BoardWatcher.swift`
- Create: `Tests/CadenceKitTests/BoardWatcherTests.swift`

**Interfaces:**
- Consumes: nothing beyond Foundation.
- Produces: `BoardWatcher` final class with `init(directory:debounce:onChange:)`, `func start()`, `func stop()`. Task 6 owns one.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/BoardWatcherTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardWatcher")
struct BoardWatcherTests {

    func makeDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func firesAfterAnAtomicWrite() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let fired = Fired()
        let watcher = BoardWatcher(directory: dir, debounce: 0.05) { fired.signal() }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(100))
        try file.mutate { $0.scratchpad = "changed" }

        #expect(await fired.wait(timeout: 2.0))
    }

    @Test func coalescesABurstOfWritesIntoOneCallback() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let counter = Counter()
        let watcher = BoardWatcher(directory: dir, debounce: 0.3) { counter.increment() }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(100))
        for index in 0..<5 {
            try file.mutate { $0.scratchpad = "write \(index)" }
        }
        try await Task.sleep(for: .milliseconds(900))

        #expect(counter.value == 1)
    }

    @Test func stopSilencesTheCallback() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let counter = Counter()
        let watcher = BoardWatcher(directory: dir, debounce: 0.05) { counter.increment() }
        watcher.start()
        try await Task.sleep(for: .milliseconds(100))
        watcher.stop()

        try file.mutate { $0.scratchpad = "after stop" }
        try await Task.sleep(for: .milliseconds(400))

        #expect(counter.value == 0)
    }
}

/// Minimal thread-safe helpers so the tests do not depend on a concurrency library.
final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var didFire = false

    func signal() {
        lock.lock(); didFire = true; lock.unlock()
    }

    func wait(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock(); let value = didFire; lock.unlock()
            if value { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'BoardWatcher' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/BoardWatcher.swift`:

```swift
import Foundation

/// Watches the board's containing directory and reports changes, debounced.
///
/// It watches the directory rather than board.json because an atomic write
/// renames a new file over the old one: the old inode our descriptor points at
/// is unlinked, so a file-level watch goes deaf after the very first write.
///
/// The callback arrives on this watcher's private queue, NOT the main queue.
/// Hopping to main is the consumer's job - BoardStore does it. Keeping the hop
/// out of here means the watcher carries no assumption about a running main
/// run loop, which is what makes it testable in a plain executable host.
public final class BoardWatcher {

    private let directory: URL
    private let debounce: TimeInterval
    private let onChange: () -> Void
    private let queue = DispatchQueue(label: "com.nikita.cadence.boardwatcher")

    private var source: DispatchSourceFileSystemObject?
    private var pendingWork: DispatchWorkItem?

    public init(directory: URL,
                debounce: TimeInterval = 0.15,
                onChange: @escaping () -> Void) {
        self.directory = directory
        self.debounce = debounce
        self.onChange = onChange
    }

    deinit { stop() }

    public func start() {
        guard source == nil else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in self?.scheduleCallback() }
        // The cancel handler owns closing the descriptor: cancellation is
        // asynchronous, so closing it anywhere else risks closing a descriptor
        // the source is still reading.
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }

    public func stop() {
        pendingWork?.cancel()
        pendingWork = nil
        source?.cancel()
        source = nil
    }

    private func scheduleCallback() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pendingWork = work
        queue.asyncAfter(deadline: .now() + debounce, execute: work)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 3 tests in the `BoardWatcher` suite. The whole run takes about a second now — these are the only tests that wait on wall-clock time.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardWatcher.swift Tests/CadenceKitTests/BoardWatcherTests.swift
git commit -m "feat: debounced directory watcher for board changes"
```

---

### Task 6: BoardStore — observable board state

**Files:**
- Create: `Sources/CadenceKit/Board/BoardStore.swift`
- Modify: `Tests/CadenceKitTests/BoardFileTests.swift` (append a `BoardStore` suite)

**Interfaces:**
- Consumes: `BoardFile`, `BoardWatcher`, `BoardEngine`, `Board`, `BoardTask`.
- Produces: `BoardStore` final class conforming to `ObservableObject`, with `@Published public private(set) var board: Board`, `var visibleTasks: [BoardTask]`, `init(file:startWatching:)`, `func reload()`, `func rename(taskID:to:)`, `func dismiss(taskID:)`, `func setPinned(taskID:_:)`, `func setScratchpad(_:)`. Phase 2's views bind to this.

- [ ] **Step 1: Write the failing test**

Append to `Tests/CadenceKitTests/BoardFileTests.swift`:

```swift
@Suite("BoardStore")
struct BoardStoreTests {

    func makeStore() throws -> (BoardStore, BoardFile) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = BoardFile(directory: dir)
        // startWatching: false keeps these tests synchronous and deterministic.
        return (BoardStore(file: file, startWatching: false), file)
    }

    func task(branch: String = "TRA-1-alpha", archivedAt: Date? = nil) -> BoardTask {
        BoardTask(branch: branch, repoKey: "/repo/.git", repoLabel: "repo",
                  repoPath: "/repo", createdAt: Date(timeIntervalSince1970: 1),
                  lastSeenAt: Date(timeIntervalSince1970: 1), archivedAt: archivedAt)
    }

    @Test func visibleTasksExcludeArchived() throws {
        let (store, file) = try makeStore()
        try file.mutate { $0.tasks = [task(branch: "alpha"),
                                      task(branch: "beta", archivedAt: Date())] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["alpha"])
    }

    @Test func visibleTasksAreNewestFirst() throws {
        let (store, file) = try makeStore()
        var older = task(branch: "older")
        older.lastSeenAt = Date(timeIntervalSince1970: 100)
        var newer = task(branch: "newer")
        newer.lastSeenAt = Date(timeIntervalSince1970: 900)
        try file.mutate { $0.tasks = [older, newer] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["newer", "older"])
    }

    @Test func emptyBranchesSinkBelowBranchesWithCommits() throws {
        let (store, file) = try makeStore()
        var empty = task(branch: "flag-cleanup")
        empty.commitCount = 0
        empty.lastSeenAt = Date(timeIntervalSince1970: 9_000)   // touched most recently
        var working = task(branch: "TRA-14872-bulk-line-edit")
        working.commitCount = 12
        working.lastSeenAt = Date(timeIntervalSince1970: 100)   // cut this morning
        try file.mutate { $0.tasks = [empty, working] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["TRA-14872-bulk-line-edit", "flag-cleanup"])
    }

    @Test func pinnedArchivedTasksSinkBelowLiveOnes() throws {
        let (store, file) = try makeStore()
        var archived = task(branch: "shipped", archivedAt: Date(timeIntervalSince1970: 50))
        archived.pinned = true
        archived.lastSeenAt = Date(timeIntervalSince1970: 9_000)
        let live = task(branch: "in-progress")
        try file.mutate { $0.tasks = [archived, live] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["in-progress", "shipped"])
    }

    @Test func renamePersistsAndTrims() throws {
        let (store, file) = try makeStore()
        let existing = task()
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.rename(taskID: existing.id, to: "  Widget Dashboard  ")
        #expect(store.board.tasks[0].name == "Widget Dashboard")
        #expect(file.read().tasks[0].name == "Widget Dashboard")
    }

    @Test func renameToEmptyClearsTheName() throws {
        let (store, file) = try makeStore()
        var existing = task()
        existing.name = "Old Name"
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.rename(taskID: existing.id, to: "   ")
        #expect(store.board.tasks[0].name == nil)
    }

    @Test func dismissRemovesTheTask() throws {
        let (store, file) = try makeStore()
        let existing = task()
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.dismiss(taskID: existing.id)
        #expect(store.board.tasks.isEmpty)
        #expect(file.read().tasks.isEmpty)
    }

    @Test func pinKeepsArchivedTaskVisible() throws {
        let (store, file) = try makeStore()
        let existing = task(archivedAt: Date())
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        #expect(store.visibleTasks.isEmpty)
        store.setPinned(taskID: existing.id, true)
        #expect(store.visibleTasks.count == 1)
    }

    @Test func scratchpadPersists() throws {
        let (store, file) = try makeStore()
        store.setScratchpad("ping Dan re QA env")
        #expect(file.read().scratchpad == "ping Dan re QA env")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'BoardStore' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/BoardStore.swift`:

```swift
import Foundation
import Combine

/// Single source of truth for the board in the app process. Mirrors CycleStore:
/// owns its state, persists every mutation, and republishes when an outside
/// process changes the file underneath it.
public final class BoardStore: ObservableObject {

    @Published public private(set) var board: Board

    private let file: BoardFile
    private var watcher: BoardWatcher?

    public init(file: BoardFile = BoardFile(), startWatching: Bool = true) {
        self.file = file
        self.board = file.read()
        guard startWatching else { return }
        // BoardWatcher fires on its own queue, so the hop to main happens here:
        // @Published drives SwiftUI and must be touched on the main thread.
        watcher = BoardWatcher(directory: file.directory) { [weak self] in
            DispatchQueue.main.async { self?.reload() }
        }
        watcher?.start()
    }

    deinit { watcher?.stop() }

    // MARK: - Derived state

    /// Board rows in priority order: live work above pinned-but-archived,
    /// branches with commits above branches with none, then most recently
    /// touched. Sorting on lastSeenAt alone sinks a Shippable Unit branch cut at
    /// 08:00 and worked all day below a branch touched once in the afternoon.
    public var visibleTasks: [BoardTask] {
        board.tasks
            .filter(BoardEngine.isVisible)
            .sorted { left, right in
                let leftLive = left.archivedAt == nil
                let rightLive = right.archivedAt == nil
                if leftLive != rightLive { return leftLive }
                // nil means not measured yet, which must not rank as empty.
                let leftHasWork = (left.commitCount ?? 1) > 0
                let rightHasWork = (right.commitCount ?? 1) > 0
                if leftHasWork != rightHasWork { return leftHasWork }
                return left.lastSeenAt > right.lastSeenAt
            }
    }

    public var scratchpad: String { board.scratchpad }
    public var nudge: Nudge? { board.nudge }

    // MARK: - Mutations

    /// Re-reads from disk. Called by the watcher and on view appear.
    public func reload() {
        board = file.read()
    }

    /// An empty name clears it, so the task falls back to its provisional name
    /// rather than showing a blank row.
    public func rename(taskID: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        apply { board in
            guard let index = board.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            board.tasks[index].name = trimmed.isEmpty ? nil : trimmed
        }
    }

    public func dismiss(taskID: UUID) {
        apply { board in board.tasks.removeAll { $0.id == taskID } }
    }

    public func setPinned(taskID: UUID, _ pinned: Bool) {
        apply { board in
            guard let index = board.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            board.tasks[index].pinned = pinned
        }
    }

    public func setScratchpad(_ text: String) {
        apply { board in board.scratchpad = text }
    }

    /// Every mutation goes through the file lock, because the CLI may be writing
    /// at the same moment. A failed write leaves in-memory state untouched.
    private func apply(_ body: (inout Board) -> Void) {
        guard let updated = try? file.mutate(body) else { return }
        board = updated
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 7 tests in the `BoardStore` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/BoardStore.swift Tests/CadenceKitTests/BoardFileTests.swift
git commit -m "feat: observable board store with cross-process reload"
```

---

### Task 7: GitContext — repo and branch detection

**Files:**
- Create: `Sources/CadenceKit/Board/GitContext.swift`
- Create: `Tests/CadenceKitTests/GitContextTests.swift`

**Interfaces:**
- Consumes: nothing beyond Foundation.
- Produces: `GitProbing` protocol with `func run(_ arguments: [String], in directory: URL) throws -> String`; `GitCLI` struct conforming to it; `GitContext` struct with `branch`, `repoKey`, `repoLabel`, `repoPath` and `static func detect(in:git:) -> GitContext?`. Task 8 calls `detect`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/GitContextTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

/// Canned git output, so no test spawns a subprocess.
/// `output == nil` models a non-zero exit.
struct FakeGit: GitProbing {
    var output: String?

    func run(_ arguments: [String], in directory: URL) throws -> String {
        guard let output else {
            throw GitContext.GitError.commandFailed(arguments.joined(separator: " "))
        }
        return output
    }
}

@Suite("GitContext")
struct GitContextTests {

    let cwd = URL(fileURLWithPath: "/Users/dev/tradify/cadence")

    /// rev-parse prints in argument order: common dir, top level, branch.
    func git(branch: String, commonDir: String, topLevel: String) -> FakeGit {
        FakeGit(output: "\(commonDir)\n\(topLevel)\n\(branch)\n")
    }

    @Test func detectsBranchAndRepoInAPlainCheckout() {
        let context = GitContext.detect(in: cwd, git: git(
            branch: "TRA-1234-widget",
            commonDir: "/Users/dev/tradify/cadence/.git",
            topLevel: "/Users/dev/tradify/cadence"))
        #expect(context?.branch == "TRA-1234-widget")
        #expect(context?.repoKey == "/Users/dev/tradify/cadence/.git")
        #expect(context?.repoLabel == "cadence")
        #expect(context?.repoPath == "/Users/dev/tradify/cadence")
    }

    @Test func worktreesShareOneRepoKeyAndLabel() {
        let mainWorktree = GitContext.detect(in: cwd, git: git(
            branch: "main",
            commonDir: "/Users/dev/tradify/web-platform/.bare",
            topLevel: "/Users/dev/tradify/web-platform/main"))
        let featureWorktree = GitContext.detect(in: cwd, git: git(
            branch: "TRA-1-alpha",
            commonDir: "/Users/dev/tradify/web-platform/.bare",
            topLevel: "/Users/dev/tradify/web-platform/alpha"))
        #expect(mainWorktree?.repoKey == featureWorktree?.repoKey)
        #expect(featureWorktree?.repoLabel == "web-platform")
        #expect(featureWorktree?.repoPath == "/Users/dev/tradify/web-platform/alpha")
    }

    @Test func detachedHeadYieldsNoContext() {
        let context = GitContext.detect(in: cwd, git: git(
            branch: "HEAD",
            commonDir: "/Users/dev/tradify/cadence/.git",
            topLevel: "/Users/dev/tradify/cadence"))
        #expect(context == nil)
    }

    @Test func nonRepositoryYieldsNoContext() {
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: nil)) == nil)
    }

    @Test func repositoryWithNoCommitsYieldsNoContext() {
        // `git init` then `git switch -c` in the wrong directory is a real
        // mistake. rev-parse exits non-zero on an unborn HEAD, which is what
        // keeps a stray repo off the board. Guard it so a future refactor to
        // `symbolic-ref` (which succeeds on unborn) cannot silently break it.
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: nil)) == nil)
    }

    @Test func partialGitOutputYieldsNoContext() {
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: "/repo/.git\n")) == nil)
    }

    @Test func trailingWhitespaceInGitOutputIsTrimmed() {
        let context = GitContext.detect(in: cwd,
                                        git: FakeGit(output: " /repo/.git \n /repo \n TRA-1-alpha \n"))
        #expect(context?.branch == "TRA-1-alpha")
        #expect(context?.repoKey == "/repo/.git")
    }

    @Test func detectIsASingleGitInvocation() {
        // The hook budget is a fraction of a checkout, and Process launches are
        // the expensive part. rev-parse answers all three in one call.
        final class CountingGit: GitProbing, @unchecked Sendable {
            private(set) var calls = 0
            func run(_ arguments: [String], in directory: URL) throws -> String {
                calls += 1
                return "/repo/.git\n/repo\nTRA-1-alpha\n"
            }
        }
        let counting = CountingGit()
        _ = GitContext.detect(in: cwd, git: counting)
        #expect(counting.calls == 1)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find type 'GitProbing' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/GitContext.swift`:

```swift
import Foundation

/// Everything the board needs to know about the repository it was invoked in.
public protocol GitProbing: Sendable {
    func run(_ arguments: [String], in directory: URL) throws -> String
}

public struct GitCLI: GitProbing {
    public init() {}

    public func run(_ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        // Absolute path: hooks fired by GUI git clients do not inherit a useful PATH.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw GitContext.GitError.commandFailed(arguments.joined(separator: " "))
        }
        return String(decoding: data, as: UTF8.self)
    }
}

public struct GitContext: Equatable, Sendable {
    public enum GitError: Error, Equatable {
        case commandFailed(String)
    }

    public let branch: String
    public let repoKey: String      // git common dir, shared by every worktree
    public let repoLabel: String    // container directory name, for display
    public let repoPath: String     // this worktree's root

    public init(branch: String, repoKey: String, repoLabel: String, repoPath: String) {
        self.branch = branch
        self.repoKey = repoKey
        self.repoLabel = repoLabel
        self.repoPath = repoPath
    }

    /// One rev-parse call, not three. This runs inside post-checkout, where the
    /// budget is a fraction of a checkout: three sequential Process launches is
    /// most of it, one is not. rev-parse emits the answers in argument order.
    static let probeArguments = ["rev-parse",
                                 "--path-format=absolute",
                                 "--git-common-dir",
                                 "--show-toplevel",
                                 "--abbrev-ref", "HEAD"]

    /// nil when `directory` is not a repository, HEAD is detached, or the
    /// repository has no commits yet.
    ///
    /// The unborn-branch case matters: `git init` followed by `git switch -c`
    /// in the wrong directory is a real and frequent mistake, and rev-parse
    /// exits non-zero on an unborn HEAD. Relying on that keeps a stray repo out
    /// of the board rather than adding a task nobody can explain.
    public static func detect(in directory: URL, git: GitProbing) -> GitContext? {
        guard let raw = try? git.run(probeArguments, in: directory) else { return nil }
        let lines = raw
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count == 3 else { return nil }

        let commonDir = lines[0]
        let topLevel = lines[1]
        let branch = lines[2]
        guard branch != "HEAD" else { return nil }   // detached

        // The common dir is <container>/.git or <container>/.bare, so its parent
        // names the repository in both the plain and the multi-worktree layouts.
        let label = URL(fileURLWithPath: commonDir).deletingLastPathComponent().lastPathComponent

        return GitContext(branch: branch, repoKey: commonDir,
                          repoLabel: label, repoPath: topLevel)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 5 tests in the `GitContext` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/GitContext.swift Tests/CadenceKitTests/GitContextTests.swift
git commit -m "feat: worktree-aware git repository detection"
```

---

### Task 8: CLI skeleton and `task track`

**Files:**
- Create: `Sources/CadenceCLI/Arguments.swift`
- Create: `Sources/CadenceCLI/TaskCommands.swift`
- Create: `Sources/CadenceCLI/main.swift`
- Modify: `Package.swift:13-42`

Declare the target here, alongside its first sources. Insert into the
`targets:` array after the `Cadence` executable target and before
`CadenceTests`:

```swift
        // Target is CadenceCLI, not "cadence": APFS is case-insensitive, so
        // Sources/cadence would collide with Sources/Cadence. build.sh installs
        // the produced binary under the name `cadence`.
        .executableTarget(
            name: "CadenceCLI",
            dependencies: ["CadenceKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
```

**Interfaces:**
- Consumes: `BoardFile`, `BoardEngine`, `GitContext`, `GitCLI` from `CadenceKit`.
- Produces: `Arguments` struct with `init(_ raw: [String])`, `var positionals: [String]`, `func flag(_ name: String) -> Bool`, `func value(_ name: String) -> String?`, `func rest(from:) -> String?`; `enum TaskCommands` with `static func track(_:) -> Int32`. `main.swift` dispatches on the first positional. Tasks 9 and 10 extend the same dispatch.

The CLI has no test suite of its own: the `CadenceTests` host links `CadenceKit`, not `CadenceCLI`, and all the logic worth testing already lives in `BoardEngine`, `BoardFile`, and `GitContext`. This task's verification is the manual smoke test in Step 5.

- [ ] **Step 1: Write the argument parser**

Create `Sources/CadenceCLI/Arguments.swift`:

```swift
import Foundation

/// Minimal argv splitter. The package has no dependencies and the command
/// surface is small enough that swift-argument-parser is not worth pulling in.
///
/// Recognises `--flag`, `--key value`, `--key=value`, and bare positionals.
struct Arguments {
    private(set) var positionals: [String] = []
    private var flags: Set<String> = []
    private var values: [String: String] = [:]

    /// Flags that never take a value, so `--quiet list` does not swallow `list`.
    private static let valuelessFlags: Set<String> = ["quiet", "all", "json", "force", "off", "help"]

    init(_ raw: [String]) {
        var index = 0
        while index < raw.count {
            let argument = raw[index]
            if argument.hasPrefix("--") {
                let body = String(argument.dropFirst(2))
                if let equals = body.firstIndex(of: "=") {
                    values[String(body[body.startIndex..<equals])] = String(body[body.index(after: equals)...])
                } else if Self.valuelessFlags.contains(body) {
                    flags.insert(body)
                } else if index + 1 < raw.count, !raw[index + 1].hasPrefix("--") {
                    values[body] = raw[index + 1]
                    index += 1
                } else {
                    flags.insert(body)
                }
            } else {
                positionals.append(argument)
            }
            index += 1
        }
    }

    func flag(_ name: String) -> Bool { flags.contains(name) }
    func value(_ name: String) -> String? { values[name] }

    /// Positionals from `index` onward, space-joined. Used for free text such as
    /// a task name or a note, so quoting is optional at the shell.
    func rest(from index: Int) -> String? {
        guard positionals.count > index else { return nil }
        return positionals[index...].joined(separator: " ")
    }
}

/// stderr, so hook output never contaminates a caller parsing stdout.
func printError(_ message: String) {
    FileHandle.standardError.write(Data("cadence: \(message)\n".utf8))
}
```

- [ ] **Step 2: Write `task track`**

Create `Sources/CadenceCLI/TaskCommands.swift`:

```swift
import Foundation
import CadenceKit

enum TaskCommands {

    /// Registers the current branch. Called from the post-checkout hook, so it
    /// must be fast, silent, and never touch the network.
    static func track(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        guard let context = GitContext.detect(in: cwd, git: GitCLI()) else {
            if !quiet { printError("not a git repository, or HEAD is detached") }
            return 0   // nothing to do is not an error a hook should surface
        }

        guard BoardEngine.isTrackable(branch: context.branch) else {
            if !quiet { print("skipped \(context.branch)") }
            return 0
        }

        let now = Date()
        do {
            let board = try BoardFile().mutate { board in
                board.tasks = BoardEngine.track(branch: context.branch,
                                                repoKey: context.repoKey,
                                                repoLabel: context.repoLabel,
                                                repoPath: context.repoPath,
                                                in: board.tasks,
                                                now: now)
                board.tasks = BoardEngine.prune(board.tasks, now: now)
            }
            if !quiet, let task = board.tasks.first(where: {
                $0.repoKey == context.repoKey && $0.branch == context.branch
            }) {
                print("tracking \(task.displayName)  [\(task.repoLabel)/\(task.branch)]")
            }
        } catch {
            if !quiet { printError("could not update the board: \(error)") }
            return 1
        }
        return 0
    }
}
```

- [ ] **Step 3: Write the entry point**

Create `Sources/CadenceCLI/main.swift`:

```swift
import Foundation

let usage = """
cadence - Cadence board control

USAGE
  cadence task track [--quiet]        register the current branch

Run `cadence --help` for this message.
"""

let arguments = Arguments(Array(CommandLine.arguments.dropFirst()))

/// Dispatch lives in functions rather than nested switches: a top-level `switch`
/// assigning a `let` from inside a nested switch trips definite-initialisation.
func dispatchTask(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.count > 1 ? arguments.positionals[1] : nil {
    case "track": return TaskCommands.track(arguments)
    case let unknown?:
        printError("unknown task command '\(unknown)'")
        return 2
    case nil:
        printError("task needs a subcommand")
        return 2
    }
}

func dispatch(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.first {
    case "task": return dispatchTask(arguments)
    case "help", nil:
        print(usage)
        return 0
    case let unknown?:
        printError("unknown command '\(unknown)'")
        print(usage)
        return 2
    }
}

exit(dispatch(arguments))
```

- [ ] **Step 4: Build and verify the whole package still compiles**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, all existing tests still pass.

- [ ] **Step 5: Manual smoke test**

```bash
swift build --product CadenceCLI
BIN="$(swift build --product CadenceCLI --show-bin-path)/CadenceCLI"

# From this repo, on the feature branch: should track it.
"$BIN" task track
# Expected: tracking Board Widget  [cadence/feature/board-widget]

# Confirm it landed and is valid JSON.
cat ~/Library/Application\ Support/Cadence/board.json

# Idempotent: running twice must not create a second task.
"$BIN" task track
grep -c '"branch"' ~/Library/Application\ Support/Cadence/board.json
# Expected: 1

# Every one of these must exit 0 and add nothing to the board.
cd /tmp && "$BIN" task track                              # not a repository
mkdir -p /tmp/vault && cd /tmp/vault && git init -q \
    && git switch -qc some-branch && "$BIN" task track    # repo with no commits
cd <a repo on main> && "$BIN" task track                  # prints: skipped main
cd <a repo> && git checkout -q --detach HEAD \
    && "$BIN" task track                                  # detached
```

- [ ] **Step 6: Commit**

```bash
git add Package.swift Sources/CadenceCLI
git commit -m "feat: cadence CLI with task track"
```

---

### Task 9: CLI — `task name`, `list`, `rm`, `pin`, notes, nudge

**Files:**
- Modify: `Sources/CadenceCLI/TaskCommands.swift`
- Create: `Sources/CadenceCLI/NoteCommands.swift`
- Modify: `Sources/CadenceCLI/main.swift`

**Interfaces:**
- Consumes: everything from Task 8.
- Produces: `TaskCommands.name(_:)`, `TaskCommands.list(_:)`, `TaskCommands.remove(_:)`, `TaskCommands.pin(_:)`, `TaskCommands.sync(_:)`, `NoteCommands.note(_:)`, `NoteCommands.nudge(_:)` — all `(Arguments) -> Int32`. `task name` is the command the Claude Code hook and the Devin rule instruct agents to run; `sync` is what Task 10's pre-push hook calls.

- [ ] **Step 1: Add the remaining task commands**

Append to `Sources/CadenceCLI/TaskCommands.swift`, inside `enum TaskCommands`:

```swift
    /// Resolves a task in priority order: explicit --branch, then a positional
    /// id-prefix or branch, then the branch checked out in the current directory.
    ///
    /// `allowPositional` is false for `task name`, whose positionals are the new
    /// name itself and must never be read as a task selector.
    private static func resolve(_ arguments: Arguments,
                                in board: Board,
                                allowPositional: Bool) -> BoardTask? {
        if let branch = arguments.value("branch") {
            let repoKey = arguments.value("repo-key")
            return board.tasks.first {
                $0.branch == branch && (repoKey == nil || $0.repoKey == repoKey)
            }
        }
        if allowPositional, arguments.positionals.count > 2 {
            let needle = arguments.positionals[2]
            if let match = board.tasks.first(where: {
                $0.id.uuidString.lowercased().hasPrefix(needle.lowercased())
                    || $0.branch == needle
            }) {
                return match
            }
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        guard let context = GitContext.detect(in: cwd, git: GitCLI()) else { return nil }
        return board.tasks.first { $0.repoKey == context.repoKey && $0.branch == context.branch }
    }

    /// `cadence task name "Widget Dashboard"` - what agents are told to run.
    static func name(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: false) else {
            printError("no task found for this branch; run `cadence task track` first")
            return 1
        }
        guard let newName = arguments.value("name") ?? arguments.rest(from: 2),
              !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            printError("usage: cadence task name [--branch <branch>] <name>")
            return 2
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try file.mutate { board in
                guard let index = board.tasks.firstIndex(where: { $0.id == target.id }) else { return }
                board.tasks[index].name = trimmed
            }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        print("named \(target.branch): \(trimmed)")
        return 0
    }

    static func list(_ arguments: Arguments) -> Int32 {
        let board = BoardFile().read()
        let tasks = arguments.flag("all")
            ? board.tasks.sorted { $0.lastSeenAt > $1.lastSeenAt }
            : board.tasks.filter(BoardEngine.isVisible).sorted { $0.lastSeenAt > $1.lastSeenAt }

        if arguments.flag("json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(tasks) {
                print(String(decoding: data, as: UTF8.self))
            }
            return 0
        }

        guard !tasks.isEmpty else {
            print("no tasks")
            return 0
        }
        for task in tasks {
            let marker: String
            switch task.prState {
            case .none: marker = task.archivedAt == nil ? "*" : "-"
            case .draft: marker = "~"
            case .ready, .merged: marker = "-"
            case .closed: marker = "*"
            }
            let pin = task.pinned ? " (pinned)" : ""
            print("\(marker) \(task.displayName)  [\(task.repoLabel)/\(task.branch)]\(pin)")
        }
        return 0
    }

    static func remove(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: true) else {
            printError("no matching task")
            return 1
        }
        do {
            try file.mutate { board in board.tasks.removeAll { $0.id == target.id } }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        print("removed \(target.displayName)")
        return 0
    }

    static func pin(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: true) else {
            printError("no matching task")
            return 1
        }
        let pinned = !arguments.flag("off")
        try? file.mutate { board in
            guard let index = board.tasks.firstIndex(where: { $0.id == target.id }) else { return }
            board.tasks[index].pinned = pinned
        }
        print("\(pinned ? "pinned" : "unpinned") \(target.displayName)")
        return 0
    }

    /// `cadence sync` - called by the pre-push hook.
    ///
    /// In Phase 1 this only refreshes the task's lastSeenAt and repoPath. Phase 3
    /// gives it the `gh` poll. It exists now so the installed hook script never
    /// has to be rewritten: hooks on disk outlive the release that wrote them.
    static func sync(_ arguments: Arguments) -> Int32 {
        track(arguments)
    }
```

- [ ] **Step 2: Add note and nudge commands**

Create `Sources/CadenceCLI/NoteCommands.swift`:

```swift
import Foundation
import CadenceKit

enum NoteCommands {

    /// `cadence note show | set <text> | append <text>`
    static func note(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        let subcommand = arguments.positionals.count > 1 ? arguments.positionals[1] : "show"

        switch subcommand {
        case "show":
            print(file.read().scratchpad)
            return 0
        case "set", "append":
            guard let text = arguments.rest(from: 2) else {
                printError("usage: cadence note \(subcommand) <text>")
                return 2
            }
            do {
                try file.mutate { board in
                    if subcommand == "set" {
                        board.scratchpad = text
                    } else {
                        board.scratchpad = board.scratchpad.isEmpty
                            ? text
                            : board.scratchpad + "\n" + text
                    }
                }
            } catch {
                printError("could not update the board: \(error)")
                return 1
            }
            return 0
        default:
            printError("unknown note command '\(subcommand)'")
            return 2
        }
    }

    /// `cadence nudge set <text> [--provider claude]`
    /// Phase 4 generates nudges in-app; this command exists so an agent can push
    /// one directly, and so the board can be exercised before Phase 4 lands.
    static func nudge(_ arguments: Arguments) -> Int32 {
        guard arguments.positionals.count > 1, arguments.positionals[1] == "set" else {
            printError("usage: cadence nudge set <text> [--provider <name>]")
            return 2
        }
        guard let text = arguments.rest(from: 2) else {
            printError("usage: cadence nudge set <text> [--provider <name>]")
            return 2
        }
        let provider = arguments.value("provider") ?? "cli"
        do {
            try BoardFile().mutate { board in
                board.nudge = Nudge(text: text, generatedAt: Date(), provider: provider)
            }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        return 0
    }
}
```

- [ ] **Step 3: Extend the dispatcher**

Replace the body of `Sources/CadenceCLI/main.swift` with:

```swift
import Foundation

let usage = """
cadence - Cadence board control

USAGE
  cadence task track [--quiet]              register the current branch
  cadence task name [--branch <b>] <name>   set a task's 2-3 word name
  cadence task list [--all] [--json]        show tasks
  cadence task rm [<id|branch>]             remove a task
  cadence task pin [<id|branch>] [--off]    keep a task visible once archived

  cadence note show                         print the scratchpad
  cadence note set <text>                   replace the scratchpad
  cadence note append <text>                add a scratchpad line

  cadence nudge set <text> [--provider <p>] set the assistant nudge
  cadence sync                              refresh state for this branch

Without <id|branch>, commands act on the branch checked out here.
"""

let arguments = Arguments(Array(CommandLine.arguments.dropFirst()))

func dispatchTask(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.count > 1 ? arguments.positionals[1] : nil {
    case "track": return TaskCommands.track(arguments)
    case "name": return TaskCommands.name(arguments)
    case "list": return TaskCommands.list(arguments)
    case "rm": return TaskCommands.remove(arguments)
    case "pin": return TaskCommands.pin(arguments)
    case let unknown?:
        printError("unknown task command '\(unknown)'")
        return 2
    case nil:
        printError("task needs a subcommand")
        return 2
    }
}

func dispatch(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.first {
    case "task": return dispatchTask(arguments)
    case "note": return NoteCommands.note(arguments)
    case "nudge": return NoteCommands.nudge(arguments)
    case "sync": return TaskCommands.sync(arguments)
    case "help", nil:
        print(usage)
        return 0
    case let unknown?:
        printError("unknown command '\(unknown)'")
        print(usage)
        return 2
    }
}

exit(dispatch(arguments))
```

- [ ] **Step 4: Build and run the suite**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, all tests still pass.

- [ ] **Step 5: Manual smoke test**

```bash
BIN="$(swift build --product CadenceCLI --show-bin-path)/CadenceCLI"

"$BIN" task track
"$BIN" task name Widget Dashboard      # unquoted free text must work
"$BIN" task list
# Expected: * Widget Dashboard  [cadence/feature/board-widget]

"$BIN" note set "ping Dan re QA env"
"$BIN" note append "rate limit -> TRA-5501"
"$BIN" note show
# Expected: both lines

"$BIN" task pin
"$BIN" task list --json | head -20     # valid JSON, pinned: true
"$BIN" task pin --off
"$BIN" task rm
"$BIN" task list
# Expected: no tasks
```

- [ ] **Step 6: Commit**

```bash
git add Package.swift Sources/CadenceCLI
git commit -m "feat: task naming, listing, removal, pinning and notes"
```

---

### Task 10: `install-hooks` and `uninstall-hooks`

**Files:**
- Create: `Sources/CadenceKit/Board/HookScripts.swift`
- Create: `Tests/CadenceKitTests/HookScriptsTests.swift`
- Create: `Sources/CadenceCLI/HookCommands.swift`
- Modify: `Sources/CadenceCLI/main.swift`

**Interfaces:**
- Consumes: `Arguments`, `printError`, `GitCLI`.
- Produces: `HookScripts.names: [String]`, `HookScripts.script(for:binary:) -> String?` in CadenceKit; `HookCommands.install(_:) -> Int32`, `HookCommands.uninstall(_:) -> Int32` in the CLI.

Safety requirements this task must satisfy, all of them stated in the spec:

- The dispatcher must **chain** to the repository's own hook, because `core.hooksPath` overrides repo-local hooks wholesale.
- **The chain target must be resolved from `--git-common-dir`, never from `git rev-parse --git-path hooks/<name>`.** `--git-path` honours `core.hooksPath`, so under a global hooks directory it returns the dispatcher itself and the `exec` recurses without bound — a fork bomb on every checkout in every repository. Guard it further with `[ "$repo_hook" != "$0" ]`.
- It must **refuse** to overwrite an existing `core.hooksPath` pointing somewhere else, unless `--force`, and must record the old value so `uninstall-hooks` can restore it.
- It must embed an **absolute** path to the `cadence` binary, because GUI git clients do not inherit the login shell's `PATH`. Take it from `Bundle.main.executablePath`, not `CommandLine.arguments[0]` — invoked through `PATH`, argv[0] is just `cadence`.
- It must **never** fail a checkout: every invocation ends in `|| true` and the script exits 0 on its own account.

The script templates live in **CadenceKit**, not the CLI, purely so the
recursion hazard above is covered by tests instead of by review. The CLI
target is not linked into the test host.

**Never validate this task by running `install-hooks` against your real global
git config.** Create a scratch repository, point its *repo-local*
`core.hooksPath` at the generated directory, and drive checkouts there under a
hard timeout. A recursion bug here does not fail loudly; it hangs `git
checkout` forever, everywhere.

- [ ] **Step 1: Write the hook commands**

Create `Sources/CadenceCLI/HookCommands.swift`:

```swift
import Foundation
import CadenceKit

enum HookCommands {

    static let hooksDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".cadence/githooks")
    /// Where the previous core.hooksPath is stashed so uninstall can restore it.
    private static let backupKey = "cadence.previousHooksPath"

    private static func postCheckoutScript(binary: String) -> String {
        """
        #!/bin/sh
        # Installed by `cadence install-hooks`. Registers the branch you just
        # checked out on the Cadence board.
        #
        # Absolute path: git hooks fired by GUI clients do not inherit the login
        # shell's PATH.
        CADENCE_BIN="\(binary)"

        # $3 is 1 for a branch checkout, 0 for a file checkout.
        if [ "$3" = "1" ] && [ -x "$CADENCE_BIN" ]; then
            "$CADENCE_BIN" task track --quiet >/dev/null 2>&1 || true
        fi

        # core.hooksPath replaces repo-local hooks entirely, so chain to any hook
        # this repository defines rather than silently disabling it.
        repo_hook="$(git rev-parse --git-path hooks/post-checkout 2>/dev/null)"
        if [ -n "$repo_hook" ] && [ -x "$repo_hook" ]; then
            exec "$repo_hook" "$@"
        fi
        exit 0
        """
    }

    private static func prePushScript(binary: String) -> String {
        """
        #!/bin/sh
        # Installed by `cadence install-hooks`. Nudges the board to refresh PR
        # state shortly after a push, rather than waiting for the next poll.
        CADENCE_BIN="\(binary)"

        if [ -x "$CADENCE_BIN" ]; then
            "$CADENCE_BIN" sync --quiet >/dev/null 2>&1 || true
        fi

        repo_hook="$(git rev-parse --git-path hooks/pre-push 2>/dev/null)"
        if [ -n "$repo_hook" ] && [ -x "$repo_hook" ]; then
            exec "$repo_hook" "$@"
        fi
        exit 0
        """
    }

    static func install(_ arguments: Arguments) -> Int32 {
        let git = GitCLI()
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let binary = CommandLine.arguments[0].hasPrefix("/")
            ? CommandLine.arguments[0]
            : URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(CommandLine.arguments[0]).standardized.path

        let existing = try? git.run(["config", "--global", "--get", "core.hooksPath"], in: home)
        let existingPath = existing?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !existingPath.isEmpty, existingPath != hooksDirectory.path, !arguments.flag("force") {
            printError("""
                core.hooksPath is already set to \(existingPath).
                Re-run with --force to replace it; the current value will be saved \
                to git config \(backupKey) and restored by `cadence uninstall-hooks`.
                """)
            return 1
        }

        do {
            try FileManager.default.createDirectory(at: hooksDirectory,
                                                    withIntermediateDirectories: true)
            for (name, script) in [("post-checkout", postCheckoutScript(binary: binary)),
                                   ("pre-push", prePushScript(binary: binary))] {
                let url = hooksDirectory.appendingPathComponent(name)
                try Data(script.utf8).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                      ofItemAtPath: url.path)
            }
            if !existingPath.isEmpty, existingPath != hooksDirectory.path {
                _ = try git.run(["config", "--global", backupKey, existingPath], in: home)
            }
            _ = try git.run(["config", "--global", "core.hooksPath", hooksDirectory.path], in: home)
        } catch {
            printError("could not install hooks: \(error)")
            return 1
        }

        print("""
            Installed hooks in \(hooksDirectory.path)
            core.hooksPath now points there. Repo-local hooks still run.
            Binary: \(binary)
            """)
        return 0
    }

    static func uninstall(_ arguments: Arguments) -> Int32 {
        let git = GitCLI()
        let home = URL(fileURLWithPath: NSHomeDirectory())

        let current = (try? git.run(["config", "--global", "--get", "core.hooksPath"], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard current == hooksDirectory.path else {
            printError("core.hooksPath is not managed by Cadence; nothing to do")
            return 0
        }

        let previous = (try? git.run(["config", "--global", "--get", backupKey], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if previous.isEmpty {
            _ = try? git.run(["config", "--global", "--unset", "core.hooksPath"], in: home)
        } else {
            _ = try? git.run(["config", "--global", "core.hooksPath", previous], in: home)
            _ = try? git.run(["config", "--global", "--unset", backupKey], in: home)
        }
        try? FileManager.default.removeItem(at: hooksDirectory)
        print("Removed Cadence hooks\(previous.isEmpty ? "" : "; restored core.hooksPath to \(previous)")")
        return 0
    }
}
```

- [ ] **Step 2: Wire the commands into the dispatcher**

In `Sources/CadenceCLI/main.swift`, add to the `usage` string before the closing `"""`:

```
  cadence install-hooks [--force]           install the global git hooks
  cadence uninstall-hooks                   remove them and restore config
```

And add two cases to the top-level `switch`, immediately after `case "nudge":`:

```swift
case "install-hooks": status = HookCommands.install(arguments)
case "uninstall-hooks": status = HookCommands.uninstall(arguments)
```

- [ ] **Step 3: Build**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, tests pass.

- [ ] **Step 4: Manual smoke test**

Note the safety check first: this writes to your **global** git config. The refusal path is tested before the install path deliberately.

```bash
BIN="$(swift build --product CadenceCLI --show-bin-path)/CadenceCLI"

# Confirm current state, so you can restore it by hand if anything goes wrong.
git config --global --get core.hooksPath || echo "(unset)"

# Install.
"$BIN" install-hooks
git config --global --get core.hooksPath
cat ~/.cadence/githooks/post-checkout

# The real test: cut a branch in a scratch repo and see the task appear.
mkdir -p /tmp/cadence-hook-test && cd /tmp/cadence-hook-test
git init -q && git commit -q --allow-empty -m "init"
git checkout -q -b TRA-9999-hook-smoke
"$BIN" task list
# Expected: * Hook Smoke  [cadence-hook-test/TRA-9999-hook-smoke]

# Chaining: a repo-local hook must still run.
printf '#!/bin/sh\necho "repo hook ran"\n' > .git/hooks/post-checkout
chmod +x .git/hooks/post-checkout
git checkout -q -b TRA-9998-chain-check
# Expected: "repo hook ran" appears

# Clean up.
cd - && rm -rf /tmp/cadence-hook-test
"$BIN" task rm TRA-9999-hook-smoke
"$BIN" task rm TRA-9998-chain-check
"$BIN" uninstall-hooks
git config --global --get core.hooksPath || echo "(unset, as before)"
```

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceCLI/HookCommands.swift Sources/CadenceCLI/main.swift
git commit -m "feat: chained global git hook installer"
```

---

### Task 11: Ship the CLI with the app

**Files:**
- Modify: `build.sh:7-23`
- Modify: `README.md`

**Interfaces:**
- Consumes: the `CadenceCLI` product.
- Produces: `Cadence.app/Contents/MacOS/cadence` and a `~/.local/bin/cadence` symlink.

- [ ] **Step 1: Extend build.sh**

Replace `build.sh` lines 7-23 with:

```bash
# --product: the test target cannot compile in release (@testable needs testability),
# so build the two shipping products explicitly.
swift build -c release --product Cadence
swift build -c release --product CadenceCLI

APP="build/Cadence.app"
BIN_DIR="$(swift build -c release --product Cadence --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Cadence" "$APP/Contents/MacOS/Cadence"
# Target is CadenceCLI because APFS is case-insensitive and Sources/cadence would
# collide with Sources/Cadence. It ships under the name people actually type.
cp "$BIN_DIR/CadenceCLI" "$APP/Contents/MacOS/cadence"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Icon is optional: scripts/makeicon.swift generates build/AppIcon.icns
if [ -f "build/AppIcon.icns" ]; then
    cp "build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --sign - "$APP"
echo "Built $APP"

# Put `cadence` on PATH without sudo. ~/.local/bin is where claude and devin live.
LINK_DIR="$HOME/.local/bin"
mkdir -p "$LINK_DIR"
ln -sf "$PWD/$APP/Contents/MacOS/cadence" "$LINK_DIR/cadence"
echo "Linked $LINK_DIR/cadence"
case ":$PATH:" in
    *":$LINK_DIR:"*) ;;
    *) echo "Note: $LINK_DIR is not on your PATH; add it before running install-hooks." ;;
esac
```

- [ ] **Step 2: Run the build**

Run: `./build.sh`
Expected: `Built build/Cadence.app` and `Linked /Users/<you>/.local/bin/cadence`.

- [ ] **Step 3: Verify the shipped binary works**

```bash
cadence help
cadence task list
```

Expected: usage text, then the current board.

Note: the symlink points into the repository's `build/` directory, so `./build.sh` must be re-run after pulling changes, and moving the repo breaks the link. That is the right trade for a personal tool — a copy into `~/.local/bin` would silently go stale instead.

- [ ] **Step 4: Document it in the README**

In `README.md`, add a section immediately before `## License`:

```markdown
## Board (in development)

Cadence also tracks the branches you have in flight. A global git hook
registers every branch you check out, agents name it in two or three words,
and it leaves the board once its pull request is ready for review.

```bash
./build.sh              # also links `cadence` into ~/.local/bin
cadence install-hooks   # chains to your repo-local hooks, never replaces them
cadence task list
```

`cadence uninstall-hooks` restores your previous `core.hooksPath`.
Board state lives in `~/Library/Application Support/Cadence/board.json`.
```

Also add to the Development section's command list:

```bash
swift build --product CadenceCLI   # build just the CLI
```

- [ ] **Step 5: Commit**

```bash
git add build.sh README.md
git commit -m "build: ship the cadence CLI inside the app bundle"
```

---

## Workload validation

This plan was replayed against a synthetic trace of one heavy working day:
four repositories, eighteen branches, five concurrent agent sessions, eight
pull requests, a production incident, and a dozen mechanical mistakes. The
trace was written by an agent given no knowledge of Cadence, so the mess in
it is not shaped to flatter the design. Six failures surfaced; the rules
above are the fixes. Each scenario below must hold.

| Scenario from the trace | Required behaviour |
|---|---|
| `git branch -m old new`, then push and delete the old remote branch | Task for `old` archives as "branch gone" on the next reconcile. Naive `post-checkout`-only capture strands it forever, because a rename fires no hook. |
| Branch cut at 11:09, never committed to, never pushed | Archives as "abandoned" after 3 days. Without this the board accumulates one dead row per abandoned idea, permanently. |
| Two agents on one ticket: `bulk-edit-table-cells` and `devin/bulk-line-edit-virtualized` | Rows read "Bulk Edit Cells" and "Bulk Line Virtualized", not two variations of "Bulk Edit". |
| `hotfix/quote-pdf-export` exists in two different repos | Two distinct tasks, each labelled with its repo. |
| One branch force-checked-out into a second worktree, which is later removed | One task throughout; `repoPath` re-derived rather than left pointing at a deleted directory. |
| `git checkout 7c41f9e2` (detached), `git checkout --force main` mid-rebase | No task from either. |
| `git init` in a notes folder, then `git switch -c` | No task. rev-parse fails on an unborn HEAD, and the test above pins that. |
| Draft PR opened at the start of seven separate pieces of work | All seven tasks remain on the board. An "any open PR is done" rule would have emptied the board by 09:20. |
| PR closed at 12:34, reopened at 17:40, ready at 17:44 | Archived at 12:34, back on the board at 17:40, gone again at 17:44. |
| Thirty PRs opened in one repo in one day | PR state still resolves for a branch created three days ago. This is why polling is per task, not a fixed-size per-repo window. |

## Phase 1 exit criteria

- [ ] `swift run CadenceTests` passes, with new suites `BoardModels`, `BoardEngine.branches`, `BoardEngine.tasks`, `BoardFile`, `BoardStore`, `BoardWatcher`, `GitContext`.
- [ ] `./build.sh` produces `Cadence.app` containing both binaries and links `cadence`.
- [ ] `cadence install-hooks` refuses to clobber a foreign `core.hooksPath`, and chains to repo-local hooks when it does install.
- [ ] Cutting a branch in any repository makes a task appear in `cadence task list`, once, with a sensible provisional name.
- [ ] A branch checked out in two different worktrees of the same repository produces exactly one task.
- [ ] `main`, `master`, `develop`, and detached HEAD produce no task.
- [ ] `git init` in a non-repository followed by `git switch -c` produces no task.
- [ ] Two branches cut for the same ticket by two agents produce two rows whose names differ in the last word.
- [ ] `BoardEngine.reconcile` archives renamed, deleted, repo-less, and never-committed branches. It is pure and fully tested in this phase; the caller that feeds it live git output arrives in Phase 3.
- [ ] The existing menu bar app is unchanged in behaviour, and `cycleConfig.v1` is untouched.

## Not in this phase

Phases 2 to 4 get their own plans, written after Phase 1 lands:

- **Phase 2** — desktop widget `NSPanel`, management window, menu bar toggle.
- **Phase 3** — `PRWatcher` and `GitHubCLI`: per-task `gh pr list --head`, the per-repo `for-each-ref` and commit counts that feed `BoardEngine.reconcile`, and `repoPath` re-derivation for removed worktrees.
- **Phase 4** — `AssistantProvider`, `claude -p` to `devin -p` fallback, nudge generation, and the Claude Code hook plus Devin rule that name tasks.

Until Phase 3 lands, `prState` stays `.none` for every task and nothing auto-archives; use `cadence task rm` to clear finished work by hand.
