# Cadence Board — Phase 3 Implementation Plan

> **Status: shipped.** The checkboxes below are the plan as written. Three
> corrections landed while executing it. `RepoSnapshot` gained
> `polledBranches`, because a snapshot could not otherwise tell "polled, and
> there is no pull request" from "the poll failed" — one failed `gh` call would
> have wiped the draft badge off live work. `BoardEngine.reconcile`'s abandoned
> rule now requires `prState == .none`: commits that have landed on the base
> read as zero ahead, so a branch with an open review was being archived out
> from under its author. And `BoardSync.apply` gates PR folding on the revival
> window itself rather than trusting the caller, so a stale snapshot cannot
> resurrect finished work and defeat pruning.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the board self-clearing — poll pull request state, reconcile against what git actually has, and let finished work leave on its own.

**Architecture:** Two probes gather facts (`gh` for pull requests, `git` for branches and commit counts) into a plain `RepoSnapshot` per repository. A **pure** `BoardSync.apply` folds those snapshots into the board. All the judgement lives in the pure function and is tested exhaustively; the probes are thin `Process` wrappers behind protocols and are never exercised by the suite.

**Tech Stack:** Foundation, `Process`, the `gh` CLI, swift-testing via the `CadenceTests` executable host. No third-party dependencies.

**Spec:** [`2026-07-29-cadence-board-design.md`](../specs/2026-07-29-cadence-board-design.md) — sections "PR state" and "Reconciliation".
**Builds on:** Phase 1's `BoardEngine.apply`, `BoardEngine.reconcile`, `BoardEngine.prune`, `BoardFile`, `GitProbing`. Phase 2's views need no change — rows already render `prState` badges and dim archived tasks.

## Global Constraints

- Platform floor **macOS 26**, Swift tools **6.2**, language mode **v5**, **zero dependencies**.
- Tests run with **`swift run CadenceTests`**, never `swift test`.
- **No test may spawn a subprocess.** Every probe sits behind a protocol and is faked. A suite that shells out to `gh` is a suite that fails on a plane.
- `gh` failure is **never fatal and never destructive**. Missing, unauthenticated, rate limited, or offline means the board keeps its last known state. Nothing archives on absent data.
- Failures isolate **per repository**. One unreachable repo must not blank the others.
- Polling is **one `gh` call per task**, never a fixed-size per-repo window. See the spec for why.
- Nothing here may block a checkout. `cadence sync` is called from `pre-push`, so it is bounded and failure-tolerant.
- No emoji. Commit after every task.

---

## File Structure

**Created:**

| Path | Responsibility |
|---|---|
| `Sources/CadenceKit/Sync/PullRequestRecord.swift` | The `gh` JSON row, and the pure mapping to `PRState` |
| `Sources/CadenceKit/Sync/RepoSnapshot.swift` | Gathered facts for one repository |
| `Sources/CadenceKit/Sync/BoardSync.swift` | **Pure**: snapshots + board + now -> board |
| `Sources/CadenceKit/Sync/GitHubCLI.swift` | `PullRequestProbing` over the `gh` binary |
| `Sources/CadenceKit/Sync/GitRepoProbe.swift` | `RepoProbing`: branches, commit counts, worktree paths |
| `Sources/CadenceKit/Sync/PRWatcher.swift` | Gathers snapshots, applies them, schedules |
| `Tests/CadenceKitTests/PRStateMapperTests.swift` | Every gh state and draft combination |
| `Tests/CadenceKitTests/BoardSyncTests.swift` | The whole reconciliation surface, daystory scenarios included |
| `Tests/CadenceKitTests/GitBaseResolverTests.swift` | Default-branch fallback chain |

**Modified:**

| Path | Change |
|---|---|
| `Sources/CadenceCLI/TaskCommands.swift` | `sync` runs a real poll instead of aliasing `track` |
| `Sources/Cadence/CadenceApp.swift` | App owns a `PRWatcher` and starts it |
| `README.md` | Board section: PR state is live |

---

### Task 1: Pull request records and state mapping

**Files:**
- Create: `Sources/CadenceKit/Sync/PullRequestRecord.swift`
- Create: `Tests/CadenceKitTests/PRStateMapperTests.swift`

**Interfaces:**
- Consumes: `PRState`.
- Produces: `PullRequestRecord` (Codable: `number: Int`, `headRefName: String`, `isDraft: Bool`, `state: String`), `PRStateMapper.prState(from: PullRequestRecord?) -> PRState`, `PRStateMapper.mostRelevant(_ records: [PullRequestRecord]) -> PullRequestRecord?`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/PRStateMapperTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("PRStateMapper")
struct PRStateMapperTests {

    func record(_ state: String, draft: Bool = false, number: Int = 7,
                head: String = "TRA-1-alpha") -> PullRequestRecord {
        PullRequestRecord(number: number, headRefName: head, isDraft: draft, state: state)
    }

    // MARK: prState

    @Test func noRecordMeansNoPullRequest() {
        #expect(PRStateMapper.prState(from: nil) == .none)
    }

    @Test func openDraftIsDraft() {
        #expect(PRStateMapper.prState(from: record("OPEN", draft: true)) == .draft(number: 7))
    }

    @Test func openNonDraftIsReady() {
        #expect(PRStateMapper.prState(from: record("OPEN")) == .ready(number: 7))
    }

    @Test func mergedIsMerged() {
        #expect(PRStateMapper.prState(from: record("MERGED")) == .merged(number: 7))
    }

    @Test func closedIsClosed() {
        #expect(PRStateMapper.prState(from: record("CLOSED")) == .closed(number: 7))
    }

    @Test func stateComparisonIsCaseInsensitive() {
        #expect(PRStateMapper.prState(from: record("open")) == .ready(number: 7))
        #expect(PRStateMapper.prState(from: record("Merged")) == .merged(number: 7))
    }

    @Test func anUnknownStateIsTreatedAsNoPullRequest() {
        // A future gh adding a state must not archive anything by accident.
        #expect(PRStateMapper.prState(from: record("QUEUED")) == .none)
    }

    @Test func aMergedDraftIsStillMerged() {
        // isDraft only qualifies OPEN.
        #expect(PRStateMapper.prState(from: record("MERGED", draft: true)) == .merged(number: 7))
    }

    // MARK: mostRelevant

    @Test func noRecordsYieldNothing() {
        #expect(PRStateMapper.mostRelevant([]) == nil)
    }

    @Test func anOpenPullRequestBeatsAClosedOne() {
        // Reopening the branch's work after an earlier PR was closed is normal.
        let records = [record("CLOSED", number: 1), record("OPEN", number: 2)]
        #expect(PRStateMapper.mostRelevant(records)?.number == 2)
    }

    @Test func mergedBeatsClosed() {
        let records = [record("CLOSED", number: 1), record("MERGED", number: 2)]
        #expect(PRStateMapper.mostRelevant(records)?.number == 2)
    }

    @Test func amongEqualsTheHighestNumberWins() {
        // gh returns newest first, but do not rely on ordering.
        let records = [record("CLOSED", number: 3), record("CLOSED", number: 9)]
        #expect(PRStateMapper.mostRelevant(records)?.number == 9)
    }

    @Test func decodesRealGhOutput() throws {
        let json = """
        [{"headRefName":"bagtoad/pr-template","isDraft":false,"number":14004,"state":"OPEN"}]
        """
        let decoded = try JSONDecoder().decode([PullRequestRecord].self, from: Data(json.utf8))
        #expect(decoded.count == 1)
        #expect(decoded[0].number == 14004)
        #expect(PRStateMapper.prState(from: decoded[0]) == .ready(number: 14004))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'PullRequestRecord' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Sync/PullRequestRecord.swift`:

```swift
import Foundation

/// One row of `gh pr list --json number,headRefName,isDraft,state`.
public struct PullRequestRecord: Codable, Equatable, Sendable {
    public let number: Int
    public let headRefName: String
    public let isDraft: Bool
    public let state: String        // OPEN, CLOSED, MERGED

    public init(number: Int, headRefName: String, isDraft: Bool, state: String) {
        self.number = number
        self.headRefName = headRefName
        self.isDraft = isDraft
        self.state = state
    }
}

public enum PRStateMapper {

    /// Maps a gh row onto the board's own state. An unrecognised state maps to
    /// `.none` rather than guessing: a future gh state must never archive work
    /// by accident.
    public static func prState(from record: PullRequestRecord?) -> PRState {
        guard let record else { return .none }
        switch record.state.uppercased() {
        case "OPEN":
            return record.isDraft ? .draft(number: record.number)
                                  : .ready(number: record.number)
        case "MERGED":
            return .merged(number: record.number)
        case "CLOSED":
            return .closed(number: record.number)
        default:
            return .none
        }
    }

    /// The record that should drive the task's state.
    ///
    /// A branch can carry several pull requests over its life - closed, then
    /// reopened as a new one. Live work wins over finished work, and among
    /// equals the newest number wins, so the board follows the current attempt
    /// rather than whatever gh happened to list first.
    public static func mostRelevant(_ records: [PullRequestRecord]) -> PullRequestRecord? {
        records.max { left, right in
            let leftRank = rank(left), rightRank = rank(right)
            if leftRank != rightRank { return leftRank < rightRank }
            return left.number < right.number
        }
    }

    private static func rank(_ record: PullRequestRecord) -> Int {
        switch record.state.uppercased() {
        case "OPEN": return 3
        case "MERGED": return 2
        case "CLOSED": return 1
        default: return 0
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 13 tests in the `PRStateMapper` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Sync/PullRequestRecord.swift Tests/CadenceKitTests/PRStateMapperTests.swift
git commit -m "feat: pull request records and state mapping"
```

---

### Task 2: The pure reconciliation

**Files:**
- Create: `Sources/CadenceKit/Sync/RepoSnapshot.swift`
- Create: `Sources/CadenceKit/Sync/BoardSync.swift`
- Create: `Tests/CadenceKitTests/BoardSyncTests.swift`

This is the heart of the phase. Everything else is plumbing that feeds it.

**Interfaces:**
- Consumes: `Board`, `BoardTask`, `BoardEngine`, `PRStateMapper`, `RepoSnapshot`.
- Produces: `RepoSnapshot` (struct: `repoKey`, `repoPathExists: Bool`, `replacementRepoPath: String?`, `localBranches: Set<String>`, `pullRequests: [String: PullRequestRecord]`, `commitCounts: [String: Int]`, `probeFailed: Bool`), `BoardSync.apply(_ snapshots:to:now:) -> Board`, `BoardSync.tasksNeedingPoll(_:now:) -> [BoardTask]`, `BoardSync.repoKeys(needingPoll:now:) -> [String]`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/BoardSyncTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardSync")
struct BoardSyncTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func later(_ days: Double) -> Date { t0.addingTimeInterval(days * 86_400) }

    let repoKey = "/repo/.bare"

    func task(_ branch: String,
              repoKey: String? = nil,
              prState: PRState = .none,
              archivedAt: Date? = nil,
              pinned: Bool = false,
              lastSeen: Date? = nil) -> BoardTask {
        BoardTask(branch: branch, repoKey: repoKey ?? self.repoKey, repoLabel: "repo",
                  repoPath: "/repo/main", createdAt: t0, lastSeenAt: lastSeen ?? t0,
                  prState: prState, archivedAt: archivedAt, pinned: pinned)
    }

    /// By default every local branch counts as successfully polled, which is
    /// the normal case. `polled:` overrides it to model a partial gh failure.
    func snapshot(branches: Set<String>,
                  polled: Set<String>? = nil,
                  prs: [String: PullRequestRecord] = [:],
                  commits: [String: Int] = [:],
                  repoPathExists: Bool = true,
                  replacementRepoPath: String? = nil,
                  probeFailed: Bool = false) -> RepoSnapshot {
        RepoSnapshot(repoKey: repoKey,
                     repoPathExists: repoPathExists,
                     replacementRepoPath: replacementRepoPath,
                     localBranches: branches,
                     polledBranches: polled ?? branches,
                     pullRequests: prs,
                     commitCounts: commits,
                     probeFailed: probeFailed)
    }

    func pr(_ state: String, draft: Bool = false, number: Int = 7,
            head: String) -> PullRequestRecord {
        PullRequestRecord(number: number, headRefName: head, isDraft: draft, state: state)
    }

    func board(_ tasks: [BoardTask]) -> Board {
        Board(tasks: tasks)
    }

    // MARK: PR state application

    @Test func aDraftPullRequestKeepsTheTaskOnTheBoard() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("OPEN", draft: true, head: "a")])],
            to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].prState == .draft(number: 7))
        #expect(BoardEngine.isVisible(result.tasks[0]))
    }

    @Test func aReadyPullRequestArchivesTheTask() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("OPEN", head: "a")])],
            to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].prState == .ready(number: 7))
        #expect(result.tasks[0].archivedAt == later(1))
    }

    @Test func aMergedPullRequestArchivesTheTask() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("MERGED", head: "a")])],
            to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].archivedAt == later(1))
    }

    @Test func noPullRequestLeavesTheTaskActive() {
        let result = BoardSync.apply([snapshot(branches: ["a"])],
                                     to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].prState == .none)
        #expect(result.tasks[0].archivedAt == nil)
    }

    @Test func aReopenedPullRequestBringsTheTaskBack() {
        let archived = task("a", prState: .closed(number: 7), archivedAt: later(1))
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("OPEN", draft: true, head: "a")])],
            to: board([archived]), now: later(2))
        #expect(result.tasks[0].archivedAt == nil)
        #expect(BoardEngine.isVisible(result.tasks[0]))
    }

    // MARK: reconciliation

    @Test func aRenamedBranchIsArchived() {
        // `git branch -m` fires no hook; the old name simply stops existing.
        let result = BoardSync.apply([snapshot(branches: ["feature/TRA-15002-radix"])],
                                     to: board([task("radix-dialog-migration")]),
                                     now: later(1))
        #expect(result.tasks[0].archiveReason == "branch gone")
    }

    @Test func aDeletedRepositoryArchivesItsTasks() {
        let result = BoardSync.apply([snapshot(branches: [], repoPathExists: false)],
                                     to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].archiveReason == "repo gone")
    }

    @Test func aBranchWithNoCommitsIsAbandonedAfterThreeDays() {
        let result = BoardSync.apply(
            [snapshot(branches: ["flag-cleanup"], commits: ["flag-cleanup": 0])],
            to: board([task("flag-cleanup")]), now: later(4))
        #expect(result.tasks[0].archiveReason == "abandoned")
    }

    @Test func aBranchWithCommitsIsNeverAbandoned() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], commits: ["a": 4])],
            to: board([task("a")]), now: later(90))
        #expect(result.tasks[0].archivedAt == nil)
        #expect(result.tasks[0].commitCount == 4)
    }

    @Test func anOpenPullRequestOutranksTheAbandonedRule() {
        // A pushed branch whose commits landed on the base still has an open PR.
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("OPEN", draft: true, head: "a")],
                      commits: ["a": 0])],
            to: board([task("a")]), now: later(90))
        #expect(result.tasks[0].archivedAt == nil)
    }

    // MARK: failure isolation

    @Test func aFailedProbeChangesNothing() {
        let before = task("a")
        let result = BoardSync.apply([snapshot(branches: [], probeFailed: true)],
                                     to: board([before]), now: later(1))
        #expect(result.tasks[0] == before)
    }

    @Test func aBranchWhoseGhCallFailedKeepsItsState() {
        // Partial failure: the repo listed fine, but this branch's gh call did
        // not. Mapping that to .none would wipe the draft badge off live work.
        let before = task("a", prState: .draft(number: 7))
        let result = BoardSync.apply([snapshot(branches: ["a"], polled: [])],
                                     to: board([before]), now: later(1))
        #expect(result.tasks[0].prState == .draft(number: 7))
        #expect(result.tasks[0].archivedAt == nil)
    }

    @Test func aRepoWithNoSnapshotIsUntouched() {
        let other = task("b", repoKey: "/elsewhere/.git")
        let result = BoardSync.apply([snapshot(branches: ["a"])],
                                     to: board([task("a"), other]), now: later(1))
        #expect(result.tasks[1] == other)
    }

    @Test func oneBrokenRepoDoesNotAffectAnother() {
        let good = RepoSnapshot(repoKey: "/good/.git", repoPathExists: true,
                                replacementRepoPath: nil, localBranches: ["a"],
                                pullRequests: ["a": pr("MERGED", head: "a")],
                                commitCounts: [:], probeFailed: false)
        let bad = RepoSnapshot(repoKey: "/bad/.git", repoPathExists: true,
                               replacementRepoPath: nil, localBranches: [],
                               pullRequests: [:], commitCounts: [:], probeFailed: true)
        let result = BoardSync.apply([good, bad],
                                     to: board([task("a", repoKey: "/good/.git"),
                                                task("a", repoKey: "/bad/.git")]),
                                     now: later(1))
        #expect(result.tasks[0].archivedAt == later(1))
        #expect(result.tasks[1].archivedAt == nil)
    }

    // MARK: repoPath repair

    @Test func aRemovedWorktreeIsRepointed() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], repoPathExists: false,
                      replacementRepoPath: "/repo/other")],
            to: board([task("a")]), now: later(1))
        #expect(result.tasks[0].repoPath == "/repo/other")
        // A replacement exists, so the repository is present: do not archive.
        #expect(result.tasks[0].archivedAt == nil)
    }

    // MARK: pinning and pruning

    @Test func pinnedTasksStayVisibleOnceArchived() {
        let result = BoardSync.apply(
            [snapshot(branches: ["a"], prs: ["a": pr("MERGED", head: "a")])],
            to: board([task("a", pinned: true)]), now: later(1))
        #expect(result.tasks[0].archivedAt == later(1))
        #expect(BoardEngine.isVisible(result.tasks[0]))
    }

    @Test func longArchivedTasksArePruned() {
        let old = task("a", prState: .merged(number: 1), archivedAt: t0)
        let result = BoardSync.apply([snapshot(branches: ["a"])],
                                     to: board([old]), now: later(40))
        #expect(result.tasks.isEmpty)
    }

    @Test func theScratchpadAndNudgeSurvive() {
        var input = board([task("a")])
        input.scratchpad = "ping Dan"
        input.nudge = Nudge(text: "two sentences", generatedAt: t0, provider: "cli")
        let result = BoardSync.apply([snapshot(branches: ["a"])], to: input, now: later(1))
        #expect(result.scratchpad == "ping Dan")
        #expect(result.nudge == input.nudge)
    }

    // MARK: poll selection

    @Test func activeTasksAreatPolled() {
        let tasks = [task("a")]
        #expect(BoardSync.tasksNeedingPoll(tasks, now: later(1)).count == 1)
    }

    @Test func recentlyArchivedTasksAreStillPolled() {
        // Within the revival window, so a reopened PR can bring it back.
        let tasks = [task("a", archivedAt: later(1))]
        #expect(BoardSync.tasksNeedingPoll(tasks, now: later(3)).count == 1)
    }

    @Test func longArchivedTasksAreNotPolled() {
        let tasks = [task("a", archivedAt: t0)]
        #expect(BoardSync.tasksNeedingPoll(tasks, now: later(20)).isEmpty)
    }

    @Test func repoKeysAreDeduplicated() {
        let tasks = [task("a"), task("b"), task("c", repoKey: "/other/.git")]
        #expect(Set(BoardSync.repoKeys(needingPoll: tasks, now: later(1)))
                == Set([repoKey, "/other/.git"]))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'RepoSnapshot' in scope`.

- [ ] **Step 3: Write the snapshot**

Create `Sources/CadenceKit/Sync/RepoSnapshot.swift`:

```swift
import Foundation

/// Everything one polling round learned about a single repository.
///
/// A plain value with no behaviour, so the decisions that act on it can be a
/// pure function and the code that gathers it can stay dumb.
public struct RepoSnapshot: Equatable, Sendable {
    public let repoKey: String
    /// Whether the task's recorded repoPath still exists on disk.
    public let repoPathExists: Bool
    /// A still-valid worktree path, when the recorded one has gone.
    public let replacementRepoPath: String?
    public let localBranches: Set<String>
    /// Branches whose gh call **succeeded**, whether or not it found anything.
    ///
    /// This is the difference between "polled, and there is no pull request"
    /// and "the poll failed". Without it a single failed gh call would map to
    /// `.none` and wipe a draft badge off a task that has one.
    public let polledBranches: Set<String>
    public let pullRequests: [String: PullRequestRecord]   // branch -> most relevant
    public let commitCounts: [String: Int]                 // branch -> commits ahead of base
    /// Set when probing this repository failed. The board then leaves every
    /// task in it exactly as it was: absent data must never archive work.
    public let probeFailed: Bool

    public init(repoKey: String,
                repoPathExists: Bool,
                replacementRepoPath: String?,
                localBranches: Set<String>,
                polledBranches: Set<String> = [],
                pullRequests: [String: PullRequestRecord],
                commitCounts: [String: Int],
                probeFailed: Bool) {
        self.repoKey = repoKey
        self.repoPathExists = repoPathExists
        self.replacementRepoPath = replacementRepoPath
        self.localBranches = localBranches
        self.polledBranches = polledBranches
        self.pullRequests = pullRequests
        self.commitCounts = commitCounts
        self.probeFailed = probeFailed
    }
}
```

- [ ] **Step 4: Write the pure fold**

Create `Sources/CadenceKit/Sync/BoardSync.swift`:

```swift
import Foundation

/// Folds gathered repository facts into the board. Pure, so the entire
/// reconciliation surface is testable without spawning gh or git.
public enum BoardSync {

    /// Applies one polling round.
    ///
    /// Order matters. PR state is applied first, because an open pull request
    /// is the strongest evidence a branch is alive and must outrank the
    /// heuristics. Reconciliation - branch gone, repo gone, abandoned - runs
    /// second and only touches tasks the PR pass left active. Pruning is last.
    public static func apply(_ snapshots: [RepoSnapshot],
                             to board: Board,
                             now: Date) -> Board {
        var updated = board
        for snapshot in snapshots where !snapshot.probeFailed {
            updated.tasks = applyOne(snapshot, to: updated.tasks, now: now)
        }
        updated.tasks = BoardEngine.prune(updated.tasks, now: now)
        return updated
    }

    private static func applyOne(_ snapshot: RepoSnapshot,
                                 to tasks: [BoardTask],
                                 now: Date) -> [BoardTask] {
        var updated = tasks.map { task -> BoardTask in
            guard task.repoKey == snapshot.repoKey else { return task }
            var next = task

            // Repoint a task whose worktree was removed while its branch lives.
            if !snapshot.repoPathExists, let replacement = snapshot.replacementRepoPath {
                next.repoPath = replacement
            }
            if let count = snapshot.commitCounts[task.branch] {
                next.commitCount = count
            }
            // Only fold in PR state for branches whose gh call succeeded. A
            // branch we failed to poll keeps whatever state it had; mapping a
            // failure to .none would clear a draft badge off live work.
            if snapshot.polledBranches.contains(task.branch) {
                next = BoardEngine.apply(
                    prState: PRStateMapper.prState(from: snapshot.pullRequests[task.branch]),
                    to: next,
                    now: now)
            }
            return next
        }

        // A replacement path means the repository is still there, just not at
        // the recorded worktree, so it is not "repo gone".
        let repoExists = snapshot.repoPathExists || snapshot.replacementRepoPath != nil
        updated = BoardEngine.reconcile(updated,
                                        repoKey: snapshot.repoKey,
                                        existingBranches: snapshot.localBranches,
                                        repoExists: repoExists,
                                        now: now)
        return updated
    }

    /// Tasks worth a gh call: everything visible, plus anything archived
    /// recently enough that a reopened pull request should revive it.
    public static func tasksNeedingPoll(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { task in
            guard let archivedAt = task.archivedAt else { return true }
            return now.timeIntervalSince(archivedAt) < BoardEngine.archiveRevivalWindow
        }
    }

    /// Distinct repositories the round needs to visit.
    public static func repoKeys(needingPoll tasks: [BoardTask], now: Date) -> [String] {
        var seen = Set<String>()
        return tasksNeedingPoll(tasks, now: now).compactMap { task in
            seen.insert(task.repoKey).inserted ? task.repoKey : nil
        }
    }
}

```

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 22 tests in the `BoardSync` suite.

- [ ] **Step 6: Commit**

```bash
git add Sources/CadenceKit/Sync Tests/CadenceKitTests/BoardSyncTests.swift
git commit -m "feat: pure board reconciliation from repository snapshots"
```

---

### Task 3: The gh probe

**Files:**
- Create: `Sources/CadenceKit/Sync/GitHubCLI.swift`

**Interfaces:**
- Consumes: `PullRequestRecord`.
- Produces: `PullRequestProbing` protocol with `pullRequests(head:in:) throws -> [PullRequestRecord]`; `GitHubCLI` conforming to it, with `init(executablePath:)` and a `static func resolveExecutable() -> String?`.

No tests: this is a `Process` invocation and a `JSONDecoder` call, both already
covered — the decoding by Task 1, the decision-making by Task 2.

- [ ] **Step 1: Write it**

Create `Sources/CadenceKit/Sync/GitHubCLI.swift`:

```swift
import Foundation

public protocol PullRequestProbing: Sendable {
    /// Pull requests whose head is `branch`, in any state.
    func pullRequests(head branch: String, in directory: URL) throws -> [PullRequestRecord]
}

public struct GitHubCLI: PullRequestProbing {

    public enum GitHubError: Error, Equatable {
        case notInstalled
        case commandFailed(Int32)
    }

    private let executablePath: String

    public init(executablePath: String) {
        self.executablePath = executablePath
    }

    /// A GUI app launched from Finder does not inherit the login shell's PATH,
    /// so gh has to be found explicitly. The common install locations are tried
    /// before falling back to asking a login shell.
    public static func resolveExecutable() -> String? {
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh",
                          NSHomeDirectory() + "/.local/bin/gh"]
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return loginShellLookup("gh")
    }

    static func loginShellLookup(_ tool: String) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lc", "command -v \(tool)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let path = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }

    public func pullRequests(head branch: String, in directory: URL) throws -> [PullRequestRecord] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        // One call per task, never a fixed per-repo window: an active monorepo
        // opens enough pull requests in a day to push a branch out of any
        // window, and a miss reads as "no PR", which never archives.
        process.arguments = ["pr", "list",
                             "--head", branch,
                             "--state", "all",
                             "--limit", "10",
                             "--json", "number,headRefName,isDraft,state"]
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw GitHubError.commandFailed(process.terminationStatus)
        }
        return try JSONDecoder().decode([PullRequestRecord].self, from: data)
    }
}
```

- [ ] **Step 2: Build**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, tests unchanged.

- [ ] **Step 3: Commit**

```bash
git add Sources/CadenceKit/Sync/GitHubCLI.swift
git commit -m "feat: gh probe for per-branch pull request state"
```

---

### Task 4: The git probe and base resolution

**Files:**
- Create: `Sources/CadenceKit/Sync/GitRepoProbe.swift`
- Create: `Tests/CadenceKitTests/GitBaseResolverTests.swift`

**Interfaces:**
- Consumes: `GitProbing` from Phase 1.
- Produces: `RepoProbing` protocol (`localBranches(gitCommonDir:)`, `commitCount(branch:base:in:)`, `worktreePaths(gitCommonDir:)`), `GitRepoProbe` conforming to it, `GitBaseResolver.candidates(fromSymbolicRef:) -> [String]`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/GitBaseResolverTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("GitBaseResolver")
struct GitBaseResolverTests {

    @Test func aResolvedSymbolicRefLeadsTheCandidates() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: "refs/remotes/origin/main")
        #expect(candidates.first == "origin/main")
    }

    @Test func aShortSymbolicRefIsAccepted() {
        #expect(GitBaseResolver.candidates(fromSymbolicRef: "origin/develop").first == "origin/develop")
    }

    @Test func fallbacksCoverTheUsualDefaults() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: nil)
        #expect(candidates == ["origin/main", "origin/master", "main", "master"])
    }

    @Test func theResolvedRefIsNotDuplicatedInTheFallbacks() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: "refs/remotes/origin/main")
        #expect(candidates.filter { $0 == "origin/main" }.count == 1)
    }

    @Test func emptyOrWhitespaceRefsAreIgnored() {
        #expect(GitBaseResolver.candidates(fromSymbolicRef: "  ")
                == GitBaseResolver.candidates(fromSymbolicRef: nil))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: `cannot find 'GitBaseResolver' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Sync/GitRepoProbe.swift`:

```swift
import Foundation

/// Local git facts the board needs that gh cannot answer.
public protocol RepoProbing: Sendable {
    func localBranches(gitCommonDir: String) throws -> Set<String>
    func commitCount(branch: String, base: String, in directory: URL) throws -> Int
    func worktreePaths(gitCommonDir: String) throws -> [String]
    func defaultBase(in directory: URL) -> String?
}

public enum GitBaseResolver {

    /// Bases to try when counting how far a branch has moved, best first.
    ///
    /// The count has to be against the repository's default branch. Counting
    /// against remote-tracking refs instead would report zero for any branch
    /// whose commits have been pushed, and the abandoned rule would then
    /// archive live work.
    public static func candidates(fromSymbolicRef ref: String?) -> [String] {
        let fallbacks = ["origin/main", "origin/master", "main", "master"]
        guard let ref = ref?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ref.isEmpty else {
            return fallbacks
        }
        let short = ref.hasPrefix("refs/remotes/")
            ? String(ref.dropFirst("refs/remotes/".count))
            : ref
        return [short] + fallbacks.filter { $0 != short }
    }
}

public struct GitRepoProbe: RepoProbing {
    private let git: GitProbing

    public init(git: GitProbing = GitCLI()) {
        self.git = git
    }

    public func localBranches(gitCommonDir: String) throws -> Set<String> {
        let output = try git.run(["--git-dir", gitCommonDir, "for-each-ref",
                                  "--format=%(refname:short)", "refs/heads/"],
                                 in: URL(fileURLWithPath: gitCommonDir))
        return Set(output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
    }

    public func commitCount(branch: String, base: String, in directory: URL) throws -> Int {
        let output = try git.run(["rev-list", "--count", branch, "^\(base)"], in: directory)
        return Int(output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    public func worktreePaths(gitCommonDir: String) throws -> [String] {
        let output = try git.run(["--git-dir", gitCommonDir, "worktree", "list", "--porcelain"],
                                 in: URL(fileURLWithPath: gitCommonDir))
        return output.split(separator: "\n")
            .filter { $0.hasPrefix("worktree ") }
            .map { String($0.dropFirst("worktree ".count)) }
    }

    public func defaultBase(in directory: URL) -> String? {
        let ref = try? git.run(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"],
                               in: directory)
        return GitBaseResolver.candidates(fromSymbolicRef: ref).first
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 5 tests in the `GitBaseResolver` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Sync/GitRepoProbe.swift Tests/CadenceKitTests/GitBaseResolverTests.swift
git commit -m "feat: local git probe and default-base resolution"
```

---

### Task 5: The watcher

**Files:**
- Create: `Sources/CadenceKit/Sync/PRWatcher.swift`

**Interfaces:**
- Consumes: everything above, plus `BoardFile`.
- Produces: `PRWatcher` with `init(file:pullRequests:repo:)`, `func syncOnce() -> Bool`, `func start()`, `func stop()`, and `static let pollInterval: TimeInterval = 180`.

`syncOnce` is **synchronous**. Every probe underneath it is a blocking
`Process` call, so making it `async` would buy nothing and would force the CLI
— which has no run loop — into a semaphore dance to await it. The app keeps it
off the main thread by dispatching to a background queue; the CLI just calls it.

No tests: the gathering loop is a translation layer between two tested pieces —
the probes and `BoardSync.apply`. Its failure paths are exercised by
`BoardSync`'s `probeFailed` tests. Verified by Task 7's smoke.

- [ ] **Step 1: Write it**

Create `Sources/CadenceKit/Sync/PRWatcher.swift`:

```swift
import Foundation

/// Gathers repository snapshots and folds them into the board.
///
/// Every decision lives in BoardSync; this type only collects facts and
/// handles failure. A repository that cannot be probed yields a snapshot with
/// probeFailed set, which BoardSync treats as "change nothing".
public final class PRWatcher {

    public static let pollInterval: TimeInterval = 180

    private let file: BoardFile
    private let pullRequests: PullRequestProbing?
    private let repo: RepoProbing
    private var timer: Timer?

    public init(file: BoardFile = BoardFile(),
                pullRequests: PullRequestProbing? = GitHubCLI.resolveExecutable().map(GitHubCLI.init),
                repo: RepoProbing = GitRepoProbe()) {
        self.file = file
        self.pullRequests = pullRequests
        self.repo = repo
    }

    deinit { timer?.invalidate() }

    private let queue = DispatchQueue(label: "com.nikita.cadence.prwatcher")

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.syncInBackground()
        }
        syncInBackground()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Network and subprocess work, so never on the main thread.
    private func syncInBackground() {
        queue.async { [weak self] in _ = self?.syncOnce() }
    }

    /// One polling round. Returns false when nothing could be probed at all,
    /// which the CLI reports and the app renders as an unavailable chip.
    ///
    /// Synchronous on purpose: every probe below is a blocking Process call.
    @discardableResult
    public func syncOnce() -> Bool {
        let board = file.read()
        let now = Date()
        let tasks = BoardSync.tasksNeedingPoll(board.tasks, now: now)
        guard !tasks.isEmpty else { return true }

        var snapshots: [RepoSnapshot] = []
        for repoKey in BoardSync.repoKeys(needingPoll: board.tasks, now: now) {
            snapshots.append(snapshot(repoKey: repoKey,
                                      tasks: tasks.filter { $0.repoKey == repoKey }))
        }

        let updated = BoardSync.apply(snapshots, to: board, now: now)
        // Re-read under the lock: the CLI may have written while we were out
        // on the network, and a whole-board overwrite would lose that.
        try? file.mutate { current in
            current.tasks = merge(polled: updated.tasks, into: current.tasks)
        }
        return snapshots.contains { !$0.probeFailed }
    }

    /// Keeps tasks the poll never saw, and takes polled state for the rest.
    private func merge(polled: [BoardTask], into current: [BoardTask]) -> [BoardTask] {
        let byKey = Dictionary(polled.map { (Key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var result: [BoardTask] = []
        for task in current {
            if let updated = byKey[Key(task)] {
                // Preserve fields the poll has no opinion about.
                var merged = updated
                merged.name = task.name
                merged.lastSeenAt = max(task.lastSeenAt, updated.lastSeenAt)
                merged.pinned = task.pinned
                result.append(merged)
            } else {
                result.append(task)
            }
        }
        return result
    }

    private struct Key: Hashable {
        let repoKey: String
        let branch: String
        init(_ task: BoardTask) {
            repoKey = task.repoKey
            branch = task.branch
        }
    }

    private func snapshot(repoKey: String, tasks: [BoardTask]) -> RepoSnapshot {
        // Gone and broken are different outcomes and must not be conflated.
        // A repository that is not on disk archives its tasks; one that is
        // there but unreadable leaves them exactly as they were.
        guard FileManager.default.fileExists(atPath: repoKey) else {
            return RepoSnapshot(repoKey: repoKey, repoPathExists: false,
                                replacementRepoPath: nil, localBranches: [],
                                polledBranches: [], pullRequests: [:],
                                commitCounts: [:], probeFailed: false)
        }
        let branches: Set<String>
        do {
            branches = try repo.localBranches(gitCommonDir: repoKey)
        } catch {
            return failed(repoKey)
        }

        let recordedPath = tasks.first?.repoPath ?? ""
        let pathExists = FileManager.default.fileExists(atPath: recordedPath)
        let replacement = pathExists
            ? nil
            : (try? repo.worktreePaths(gitCommonDir: repoKey))?
                .first { FileManager.default.fileExists(atPath: $0) }

        let workingDirectory = URL(fileURLWithPath: pathExists ? recordedPath
                                                               : (replacement ?? recordedPath))
        let base = repo.defaultBase(in: workingDirectory)

        var records: [String: PullRequestRecord] = [:]
        var counts: [String: Int] = [:]
        var polled: Set<String> = []
        for task in tasks where branches.contains(task.branch) {
            if let base,
               let count = try? repo.commitCount(branch: task.branch, base: base,
                                                 in: workingDirectory) {
                counts[task.branch] = count
            }
            guard let pullRequests,
                  let found = try? pullRequests.pullRequests(head: task.branch,
                                                            in: workingDirectory) else {
                continue   // not polled: this branch keeps whatever state it had
            }
            polled.insert(task.branch)
            if let relevant = PRStateMapper.mostRelevant(found) {
                records[task.branch] = relevant
            }
        }

        return RepoSnapshot(repoKey: repoKey,
                            repoPathExists: pathExists,
                            replacementRepoPath: replacement,
                            localBranches: branches,
                            polledBranches: polled,
                            pullRequests: records,
                            commitCounts: counts,
                            probeFailed: false)
    }

    private func failed(_ repoKey: String) -> RepoSnapshot {
        RepoSnapshot(repoKey: repoKey, repoPathExists: true, replacementRepoPath: nil,
                     localBranches: [], polledBranches: [], pullRequests: [:],
                     commitCounts: [:], probeFailed: true)
    }
}
```

- [ ] **Step 2: Build and test**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, tests unchanged.

- [ ] **Step 3: Commit**

```bash
git add Sources/CadenceKit/Sync/PRWatcher.swift
git commit -m "feat: pull request watcher and polling loop"
```

---

### Task 6: Wire it into the CLI and the app

**Files:**
- Modify: `Sources/CadenceCLI/TaskCommands.swift`
- Modify: `Sources/Cadence/CadenceApp.swift`

- [ ] **Step 1: Make `sync` do a real poll**

In `Sources/CadenceCLI/TaskCommands.swift`, replace `sync` with:

```swift
    /// `cadence sync` - called by the pre-push hook, and by hand.
    ///
    /// Registers the current branch, then polls pull request state for the
    /// whole board. gh being missing or unauthenticated is reported once and
    /// is never an error the hook surfaces.
    static func sync(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        _ = track(arguments)

        let probed = PRWatcher().syncOnce()
        if !probed, !quiet {
            printError("could not reach gh; pull request state left unchanged")
        }
        if !quiet { _ = list(arguments) }
        return 0
    }
```

No semaphore, no box, no brace juggling — `syncOnce` is synchronous, so the
CLI simply calls it.

- [ ] **Step 2: Give the app a watcher**

In `Sources/Cadence/CadenceApp.swift`, add a stored watcher and start it:

```swift
@main
struct CadenceApp: App {
    @StateObject private var store = CycleStore()
    @StateObject private var board = BoardStore()
    @StateObject private var widget = DesktopWidgetController()
    private let watcher = PRWatcher()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(store)
                .environmentObject(board)
                .environmentObject(widget)
                .task {
                    widget.attach(board: board)
                    watcher.start()
                }
        } label: {
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.window)

        Window("Cadence Board", id: BoardWindowView.windowID) {
            BoardWindowView()
                .environmentObject(board)
        }
        .defaultSize(width: 520, height: 560)
    }
}
```

`start()` is idempotent, and the watcher writes through `BoardFile`, so the
running `BoardStore` picks the result up through the file watcher with no extra
wiring.

- [ ] **Step 3: Build and test**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, tests unchanged.

- [ ] **Step 4: Commit**

```bash
git add Sources/CadenceCLI/TaskCommands.swift Sources/Cadence/CadenceApp.swift
git commit -m "feat: real sync in the CLI and a polling watcher in the app"
```

---

### Task 7: Smoke test against a real repository

**Files:**
- Modify: `README.md`

- [ ] **Step 1: Confirm gh is usable**

```bash
gh auth status
cadence sync
```

Expected: the branch registers, the poll runs, and the task list prints. If gh
is unauthenticated the command still exits 0 and says so.

- [ ] **Step 2: Walk the lifecycle on a real branch**

```bash
cadence task list                # the current branch, no PR -> active
# open a draft PR for it, then:
cadence sync                     # -> the row shows "draft", still listed
# mark the PR ready for review, then:
cadence sync                     # -> the row leaves the board
cadence task list --all          # -> it is there, archived
```

- [ ] **Step 3: Check the failure paths**

```bash
PATH=/usr/bin:/bin cadence sync  # gh not on PATH: reports, changes nothing
cadence task list                # unchanged
```

- [ ] **Step 4: Update the README**

Replace the last paragraph of the Board section with:

```markdown
Pull request state is polled every three minutes, and on every push. A task
shows a `draft` badge while its pull request is a draft, and leaves the board
once the pull request is ready for review or merged. Renamed branches, deleted
branches, deleted repositories, and branches cut but never committed to are
archived automatically. The assistant nudge is not generated yet.

`gh` must be installed and authenticated for pull request state. Without it the
board still tracks branches; nothing archives on its own.
```

- [ ] **Step 5: Commit**

```bash
git add README.md
git commit -m "docs: pull request polling is live"
```

---

## Phase 3 exit criteria

- [ ] `swift run CadenceTests` passes, with new suites `PRStateMapper`, `BoardSync`, `GitBaseResolver`.
- [ ] No test spawns a subprocess.
- [ ] A draft pull request keeps its task listed; ready or merged removes it; closed archives it; reopening restores it.
- [ ] `gh` absent, unauthenticated, or offline changes nothing on the board and never crashes.
- [ ] One unreachable repository does not affect tasks in other repositories.
- [ ] A branch with commits is never archived by the abandoned rule, even after 90 days.

## Not in this phase

- **Phase 4** — `AssistantProvider`, `claude -p` to `devin -p` fallback, nudge generation and scheduling, the Claude Code `PostToolUse` hook and the Devin rule that make agents name tasks, and the unnamed-task backstop.
