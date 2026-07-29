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
