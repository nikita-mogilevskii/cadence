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

    @Test func prStateExposesItsNumber() {
        #expect(PRState.none.number == nil)
        #expect(PRState.draft(number: 7).number == 7)
        #expect(PRState.ready(number: 8).number == 8)
        #expect(PRState.merged(number: 9).number == 9)
        #expect(PRState.closed(number: 10).number == 10)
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
