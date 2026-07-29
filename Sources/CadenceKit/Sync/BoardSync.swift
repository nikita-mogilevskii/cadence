import Foundation

/// Folds gathered repository facts into the board. Pure, so the entire
/// reconciliation surface is testable without spawning gh or git.
public enum BoardSync {

    /// Applies one polling round.
    ///
    /// Order matters. PR state is applied first, because an open pull request
    /// is the strongest evidence a branch is alive and must outrank the
    /// heuristics. Reconciliation - branch gone, repo gone, abandoned - runs
    /// second and only touches tasks the PR pass left active. Pruning is last.
    public static func apply(_ snapshots: [RepoSnapshot],
                             to board: Board,
                             now: Date) -> Board {
        var updated = board
        for snapshot in snapshots where !snapshot.probeFailed {
            updated.tasks = applyOne(snapshot, to: updated.tasks, now: now)
        }
        updated.tasks = BoardEngine.prune(updated.tasks, now: now)
        return updated
    }

    private static func applyOne(_ snapshot: RepoSnapshot,
                                 to tasks: [BoardTask],
                                 now: Date) -> [BoardTask] {
        var updated = tasks.map { task -> BoardTask in
            guard task.repoKey == snapshot.repoKey else { return task }
            var next = task

            // Repoint a task whose worktree was removed while its branch lives.
            if !snapshot.repoPathExists, let replacement = snapshot.replacementRepoPath {
                next.repoPath = replacement
            }
            if let count = snapshot.commitCounts[task.branch] {
                next.commitCount = count
            }
            // Only fold in PR state for branches whose gh call succeeded, and
            // only while the task is still inside the revival window. A branch
            // we failed to poll keeps whatever state it had; mapping a failure
            // to .none would clear a draft badge off live work. And a task
            // archived long ago must not be resurrected by a stale snapshot -
            // this function has to hold on its own, not rely on the caller
            // having filtered correctly.
            if snapshot.polledBranches.contains(task.branch), isWithinRevivalWindow(task, now: now) {
                next = BoardEngine.apply(
                    prState: PRStateMapper.prState(from: snapshot.pullRequests[task.branch]),
                    to: next,
                    now: now)
            }
            return next
        }

        // A replacement path means the repository is still there, just not at
        // the recorded worktree, so it is not "repo gone".
        let repoExists = snapshot.repoPathExists || snapshot.replacementRepoPath != nil
        updated = BoardEngine.reconcile(updated,
                                        repoKey: snapshot.repoKey,
                                        existingBranches: snapshot.localBranches,
                                        repoExists: repoExists,
                                        now: now)
        return updated
    }

    /// Active, or archived recently enough that a reopened pull request should
    /// still be able to bring it back.
    static func isWithinRevivalWindow(_ task: BoardTask, now: Date) -> Bool {
        guard let archivedAt = task.archivedAt else { return true }
        return now.timeIntervalSince(archivedAt) < BoardEngine.archiveRevivalWindow
    }

    /// Tasks worth a gh call: everything visible, plus anything archived
    /// recently enough that a reopened pull request should revive it.
    public static func tasksNeedingPoll(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { isWithinRevivalWindow($0, now: now) }
    }

    /// Distinct repositories the round needs to visit.
    public static func repoKeys(needingPoll tasks: [BoardTask], now: Date) -> [String] {
        var seen = Set<String>()
        return tasksNeedingPoll(tasks, now: now).compactMap { task in
            seen.insert(task.repoKey).inserted ? task.repoKey : nil
        }
    }
}
