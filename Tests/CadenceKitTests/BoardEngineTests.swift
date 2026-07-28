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

    // MARK: displayName

    @Test func displayNameFallsBackToTheProvisionalName() {
        let task = BoardTask(branch: "TRA-1234-widget-dashboard",
                             repoKey: "/repo/.git", repoLabel: "repo", repoPath: "/repo",
                             createdAt: Date(timeIntervalSince1970: 1),
                             lastSeenAt: Date(timeIntervalSince1970: 1))
        #expect(task.displayName == "Widget Dashboard")
    }

    @Test func displayNamePrefersTheSuppliedName() {
        var task = BoardTask(branch: "TRA-1234-widget-dashboard",
                             repoKey: "/repo/.git", repoLabel: "repo", repoPath: "/repo",
                             createdAt: Date(timeIntervalSince1970: 1),
                             lastSeenAt: Date(timeIntervalSince1970: 1))
        task.name = "Desktop Board"
        #expect(task.displayName == "Desktop Board")
    }
}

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
        // hotfix/quote-pdf-export existing in two repos at once is a real day.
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
        #expect(result.archiveReason == "pr ready")
    }

    @Test func mergedPRArchivesTheTask() {
        let result = BoardEngine.apply(prState: .merged(number: 5), to: task(), now: later(1))
        #expect(result.archivedAt == later(1))
        #expect(result.archiveReason == "pr merged")
    }

    @Test func draftPRLeavesTaskVisible() {
        // start-ticket opens a draft PR at the beginning of the work, so a
        // draft must never remove the task.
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
        #expect(result.archiveReason == nil)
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

    @Test func reconcileLeavesAlreadyArchivedTasksAlone() {
        let archived = task(branch: "TRA-1-alpha", archivedAt: later(1))
        let result = reconciled([archived], branches: [], now: later(5))
        #expect(result[0].archivedAt == later(1))
        #expect(result[0].archiveReason == nil)
    }
}
