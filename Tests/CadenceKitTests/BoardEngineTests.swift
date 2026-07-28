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
