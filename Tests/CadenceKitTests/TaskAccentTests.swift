import Foundation
import Testing
@testable import CadenceKit

@Suite("TaskAccent")
struct TaskAccentTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func task(prState: PRState = .none, archivedAt: Date? = nil) -> BoardTask {
        BoardTask(branch: "TRA-1-alpha", repoKey: "/repo/.git", repoLabel: "repo",
                  repoPath: "/repo", createdAt: t0, lastSeenAt: t0,
                  prState: prState, archivedAt: archivedAt)
    }

    @Test func noPullRequestIsWorking() {
        #expect(TaskAccent.accent(for: task()) == .working)
    }

    @Test func aDraftPullRequestIsReview() {
        #expect(TaskAccent.accent(for: task(prState: .draft(number: 1))) == .review)
    }

    @Test func readyAndMergedAreDone() {
        #expect(TaskAccent.accent(for: task(prState: .ready(number: 1))) == .done)
        #expect(TaskAccent.accent(for: task(prState: .merged(number: 1))) == .done)
    }

    @Test func aClosedPullRequestIsDormant() {
        #expect(TaskAccent.accent(for: task(prState: .closed(number: 1))) == .dormant)
    }

    @Test func aPinnedShippedTaskStillReadsAsDone() {
        // Archived and pinned: on the board, but finished. The rail has to say
        // so, or a pinned row looks like live work.
        let shipped = task(prState: .merged(number: 1), archivedAt: t0)
        #expect(TaskAccent.accent(for: shipped) == .done)
    }

    @Test func anArchivedTaskWithoutAPullRequestIsDormant() {
        // Archived as abandoned, branch gone, or repo gone.
        #expect(TaskAccent.accent(for: task(archivedAt: t0)) == .dormant)
    }
}
