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
                                polledBranches: ["a"],
                                pullRequests: ["a": pr("MERGED", head: "a")],
                                commitCounts: [:], probeFailed: false)
        let bad = RepoSnapshot(repoKey: "/bad/.git", repoPathExists: true,
                               replacementRepoPath: nil, localBranches: [],
                               polledBranches: [], pullRequests: [:],
                               commitCounts: [:], probeFailed: true)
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

    @Test func activeTasksArePolled() {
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
