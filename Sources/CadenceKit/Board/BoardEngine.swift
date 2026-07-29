import Foundation

/// Pure decisions about what belongs on the board. No state, no side effects.
/// Public because CadenceCLI is a separate module and cannot use @testable.
public enum BoardEngine {

    /// Branches that never produce a task - long-lived integration branches
    /// and the detached-HEAD sentinel git reports.
    public static let ignoredBranches: Set<String> = ["main", "master", "develop", "HEAD"]

    public static func isTrackable(branch: String) -> Bool {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !ignoredBranches.contains(trimmed)
    }

    /// First Jira-style key in the branch, uppercased. nil when there is none.
    ///
    /// Hand-scanned rather than regex: bare-slash regex literals are off in
    /// Swift 5 language mode, and the typed-capture alternatives are noisier
    /// than the scan itself.
    public static func ticketKey(fromBranch branch: String) -> String? {
        let parts = branch.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for (index, part) in parts.enumerated() {
            // A key is a letters-only chunk followed by a digits-only chunk,
            // which is how TRA-1234 survives splitting on the hyphen.
            guard part.allSatisfy(\.isLetter), index + 1 < parts.count else { continue }
            let next = parts[index + 1]
            guard next.allSatisfy(\.isNumber) else { continue }
            return "\(part.uppercased())-\(next)"
        }
        return nil
    }

    /// Human-ish name derived from the branch, used until an agent supplies one.
    /// Strips the leading path segments and the ticket key, then title-cases.
    ///
    /// Three words or fewer: all of them. More than three: the first two and the
    /// LAST. Branch specificity lives at the end, so plain truncation collapses
    /// exactly the branches that most need telling apart - two agents working one
    /// ticket produce names like `bulk-edit-table-cells` and
    /// `bulk-line-edit-virtualized`, whose first three words are near-identical.
    public static func provisionalName(fromBranch branch: String) -> String {
        let lastSegment = branch.split(separator: "/").last.map(String.init) ?? branch
        var remainder = lastSegment
        if let key = ticketKey(fromBranch: lastSegment) {
            remainder = lastSegment.replacingOccurrences(of: key, with: "",
                                                        options: [.caseInsensitive])
        }
        let all = remainder
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        guard !all.isEmpty else { return branch }
        let words = all.count <= 3 ? all : [all[0], all[1], all[all.count - 1]]
        return words.joined(separator: " ")
    }

    // MARK: - Task collection rules

    /// How long an archived task keeps being polled, so a reopened PR can
    /// bring it back.
    public static let archiveRevivalWindow: TimeInterval = 7 * 86_400
    /// How long an archived task is kept before removal.
    public static let pruneAge: TimeInterval = 30 * 86_400
    /// A branch with no commits, untouched this long, is treated as abandoned.
    public static let abandonedAge: TimeInterval = 3 * 86_400

    public static func isVisible(_ task: BoardTask) -> Bool {
        task.archivedAt == nil || task.pinned
    }

    /// Registers a checkout. Upserts on (repoKey, branch): an existing task is
    /// touched, never duplicated, and its repoPath follows the worktree it was
    /// last seen in.
    public static func track(branch: String,
                             repoKey: String,
                             repoLabel: String,
                             repoPath: String,
                             in tasks: [BoardTask],
                             now: Date) -> [BoardTask] {
        guard isTrackable(branch: branch) else { return tasks }
        var updated = tasks
        if let index = updated.firstIndex(where: { $0.repoKey == repoKey && $0.branch == branch }) {
            updated[index].lastSeenAt = now
            updated[index].repoPath = repoPath
            updated[index].repoLabel = repoLabel
            return updated
        }
        updated.append(BoardTask(branch: branch,
                                 repoKey: repoKey,
                                 repoLabel: repoLabel,
                                 repoPath: repoPath,
                                 ticket: ticketKey(fromBranch: branch),
                                 createdAt: now,
                                 lastSeenAt: now))
        return updated
    }

    /// Folds an observed PR state into a task. Ready, merged and closed archive
    /// it; none and draft clear the archive so the task returns.
    ///
    /// Draft must not archive: the start-ticket workflow opens a draft PR at the
    /// beginning of a piece of work, so treating any open PR as done would empty
    /// the board minutes after filling it.
    public static func apply(prState: PRState, to task: BoardTask, now: Date) -> BoardTask {
        var updated = task
        updated.prState = prState
        updated.prCheckedAt = now
        switch prState {
        case .ready, .merged, .closed:
            // Keep the original timestamp so the revival window is measured
            // from when the task first left the board, not from the last poll.
            if updated.archivedAt == nil {
                updated.archivedAt = now
                updated.archiveReason = archiveReason(for: prState)
            }
        case .none, .draft:
            updated.archivedAt = nil
            updated.archiveReason = nil
        }
        return updated
    }

    private static func archiveReason(for prState: PRState) -> String {
        switch prState {
        case .ready: return "pr ready"
        case .merged: return "pr merged"
        default: return "pr closed"
        }
    }

    /// Archives what the hooks cannot see.
    ///
    /// post-checkout fires on checkout only. A `git branch -m`, a `git branch
    /// -d`, or a deleted repository leaves a task with no path off the board,
    /// and a branch cut but never committed to is permanent litter. This runs
    /// per repo on every poll.
    ///
    /// - Parameters:
    ///   - existingBranches: every local branch name in the repo, from
    ///     `for-each-ref refs/heads/`.
    ///   - repoExists: whether repoKey is still on disk.
    public static func reconcile(_ tasks: [BoardTask],
                                 repoKey: String,
                                 existingBranches: Set<String>,
                                 repoExists: Bool,
                                 now: Date) -> [BoardTask] {
        tasks.map { task in
            guard task.repoKey == repoKey, task.archivedAt == nil else { return task }
            var updated = task
            if !repoExists {
                updated.archivedAt = now
                updated.archiveReason = "repo gone"
            } else if !existingBranches.contains(task.branch) {
                updated.archivedAt = now
                updated.archiveReason = "branch gone"
            } else if task.commitCount == 0,
                      task.prState == .none,
                      now.timeIntervalSince(task.lastSeenAt) > abandonedAge {
                // A branch carrying any pull request is not "cut and
                // forgotten", whatever its commit count says. Commits that have
                // landed on the base read as zero ahead, so without this an
                // open review would be archived out from under the author.
                updated.archivedAt = now
                updated.archiveReason = "abandoned"
            }
            return updated
        }
    }

    /// Drops archived, unpinned tasks older than `pruneAge`.
    public static func prune(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { task in
            guard let archivedAt = task.archivedAt, !task.pinned else { return true }
            return now.timeIntervalSince(archivedAt) < pruneAge
        }
    }
}

public extension BoardTask {
    /// Name shown until an agent supplies one. Lives here rather than in
    /// BoardModels so the model stays behaviour-free.
    var displayName: String {
        name ?? BoardEngine.provisionalName(fromBranch: branch)
    }
}
