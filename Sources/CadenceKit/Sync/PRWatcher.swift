import Foundation

/// Gathers repository snapshots and folds them into the board.
///
/// Every decision lives in BoardSync; this type only collects facts and
/// handles failure. A repository that cannot be probed yields a snapshot with
/// probeFailed set, which BoardSync treats as "change nothing".
public final class PRWatcher {

    public static let pollInterval: TimeInterval = 180

    private let file: BoardFile
    private let pullRequests: PullRequestProbing?
    private let repo: RepoProbing
    private let queue = DispatchQueue(label: "com.nikita.cadence.prwatcher")
    private var timer: Timer?

    public init(file: BoardFile = BoardFile(),
                pullRequests: PullRequestProbing? = GitHubCLI.resolveExecutable().map(GitHubCLI.init),
                repo: RepoProbing = GitRepoProbe()) {
        self.file = file
        self.pullRequests = pullRequests
        self.repo = repo
    }

    deinit { timer?.invalidate() }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.syncInBackground()
        }
        syncInBackground()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Network and subprocess work, so never on the main thread.
    private func syncInBackground() {
        queue.async { [weak self] in _ = self?.syncOnce() }
    }

    /// One polling round. Returns false when nothing could be probed at all,
    /// which the CLI reports and the app renders as an unavailable chip.
    ///
    /// Synchronous on purpose: every probe below is a blocking Process call.
    @discardableResult
    public func syncOnce() -> Bool {
        let board = file.read()
        let now = Date()
        let tasks = BoardSync.tasksNeedingPoll(board.tasks, now: now)
        guard !tasks.isEmpty else { return true }

        var snapshots: [RepoSnapshot] = []
        for repoKey in BoardSync.repoKeys(needingPoll: board.tasks, now: now) {
            snapshots.append(snapshot(repoKey: repoKey,
                                      tasks: tasks.filter { $0.repoKey == repoKey }))
        }

        let updated = BoardSync.apply(snapshots, to: board, now: now)
        // Re-read under the lock: the CLI may have written while we were out
        // on the network, and a whole-board overwrite would lose that.
        do {
            try file.mutate { current in
                current.tasks = merge(polled: updated.tasks, into: current.tasks)
            }
        } catch {
            // Losing the lock means the round achieved nothing, whatever the
            // probes managed to find.
            return false
        }
        return snapshots.contains { !$0.probeFailed }
    }

    /// Keeps tasks the poll never saw, and takes polled state for the rest.
    private func merge(polled: [BoardTask], into current: [BoardTask]) -> [BoardTask] {
        let byKey = Dictionary(polled.map { (Key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var result: [BoardTask] = []
        for task in current {
            guard let updated = byKey[Key(task)] else {
                result.append(task)
                continue
            }
            // Preserve the fields the poll has no opinion about. A rename or a
            // pin made while we were on the network must survive.
            var merged = updated
            merged.name = task.name
            merged.lastSeenAt = max(task.lastSeenAt, updated.lastSeenAt)
            merged.pinned = task.pinned
            result.append(merged)
        }
        return result
    }

    private struct Key: Hashable {
        let repoKey: String
        let branch: String
        init(_ task: BoardTask) {
            repoKey = task.repoKey
            branch = task.branch
        }
    }

    private func snapshot(repoKey: String, tasks: [BoardTask]) -> RepoSnapshot {
        // Gone and broken are different outcomes and must not be conflated.
        // A repository that is not on disk archives its tasks; one that is
        // there but unreadable leaves them exactly as they were.
        guard FileManager.default.fileExists(atPath: repoKey) else {
            return RepoSnapshot(repoKey: repoKey, repoPathExists: false,
                                replacementRepoPath: nil, localBranches: [],
                                polledBranches: [], pullRequests: [:],
                                commitCounts: [:], probeFailed: false)
        }
        let branches: Set<String>
        do {
            branches = try repo.localBranches(gitCommonDir: repoKey)
        } catch {
            return failed(repoKey)
        }

        let recordedPath = tasks.first?.repoPath ?? ""
        let pathExists = FileManager.default.fileExists(atPath: recordedPath)
        let replacement = pathExists
            ? nil
            : (try? repo.worktreePaths(gitCommonDir: repoKey))?
                .first { FileManager.default.fileExists(atPath: $0) }

        let workingDirectory = URL(fileURLWithPath: pathExists ? recordedPath
                                                               : (replacement ?? recordedPath))
        let base = repo.defaultBase(in: workingDirectory)

        var records: [String: PullRequestRecord] = [:]
        var counts: [String: Int] = [:]
        var polled: Set<String> = []
        for task in tasks where branches.contains(task.branch) {
            if let base,
               let count = try? repo.commitCount(branch: task.branch, base: base,
                                                 in: workingDirectory) {
                counts[task.branch] = count
            }
            guard let pullRequests,
                  let found = try? pullRequests.pullRequests(head: task.branch,
                                                            in: workingDirectory) else {
                continue   // not polled: this branch keeps whatever state it had
            }
            polled.insert(task.branch)
            if let relevant = PRStateMapper.mostRelevant(found) {
                records[task.branch] = relevant
            }
        }

        return RepoSnapshot(repoKey: repoKey,
                            repoPathExists: pathExists,
                            replacementRepoPath: replacement,
                            localBranches: branches,
                            polledBranches: polled,
                            pullRequests: records,
                            commitCounts: counts,
                            probeFailed: false)
    }

    private func failed(_ repoKey: String) -> RepoSnapshot {
        RepoSnapshot(repoKey: repoKey, repoPathExists: true, replacementRepoPath: nil,
                     localBranches: [], polledBranches: [], pullRequests: [:],
                     commitCounts: [:], probeFailed: true)
    }
}
