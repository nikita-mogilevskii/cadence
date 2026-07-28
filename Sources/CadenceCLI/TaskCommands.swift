import Foundation
import CadenceKit

enum TaskCommands {

    /// Registers the current branch. Called from the post-checkout hook, so it
    /// must be fast, silent, and never touch the network.
    static func track(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

        guard let context = GitContext.detect(in: cwd, git: GitCLI()) else {
            if !quiet { printError("not a git repository, or HEAD is detached") }
            return 0   // nothing to do is not an error a hook should surface
        }

        guard BoardEngine.isTrackable(branch: context.branch) else {
            if !quiet { print("skipped \(context.branch)") }
            return 0
        }

        let now = Date()
        do {
            let board = try BoardFile().mutate { board in
                board.tasks = BoardEngine.track(branch: context.branch,
                                                repoKey: context.repoKey,
                                                repoLabel: context.repoLabel,
                                                repoPath: context.repoPath,
                                                in: board.tasks,
                                                now: now)
                board.tasks = BoardEngine.prune(board.tasks, now: now)
            }
            if !quiet, let task = board.tasks.first(where: {
                $0.repoKey == context.repoKey && $0.branch == context.branch
            }) {
                print("tracking \(task.displayName)  [\(task.repoLabel)/\(task.branch)]")
            }
        } catch {
            if !quiet { printError("could not update the board: \(error)") }
            return 1
        }
        return 0
    }
}
