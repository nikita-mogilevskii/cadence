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
