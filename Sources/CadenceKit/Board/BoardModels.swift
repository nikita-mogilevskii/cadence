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
