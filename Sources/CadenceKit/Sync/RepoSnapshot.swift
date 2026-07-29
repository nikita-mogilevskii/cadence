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
