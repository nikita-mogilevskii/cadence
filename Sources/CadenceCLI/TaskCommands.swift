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

    /// `cadence sync` - called by the pre-push hook, and by hand.
    ///
    /// Registers the current branch, then polls pull request state for the
    /// whole board. gh being missing or unauthenticated is reported and is
    /// never an error the hook surfaces.
    static func sync(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        _ = track(arguments)

        let probed = PRWatcher().syncOnce()
        if !probed, !quiet {
            printError("could not reach gh; pull request state left unchanged")
        }
        if !quiet { _ = list(arguments) }
        return 0
    }

    /// Resolves a task in priority order: explicit --branch, then a positional
    /// id-prefix or branch, then the branch checked out in the current directory.
    ///
    /// `allowPositional` is false for `task name`, whose positionals are the new
    /// name itself and must never be read as a task selector.
    private static func resolve(_ arguments: Arguments,
                                in board: Board,
                                allowPositional: Bool) -> BoardTask? {
        if let branch = arguments.value("branch") {
            let repoKey = arguments.value("repo-key")
            return board.tasks.first {
                $0.branch == branch && (repoKey == nil || $0.repoKey == repoKey)
            }
        }
        if allowPositional, arguments.positionals.count > 2 {
            let needle = arguments.positionals[2]
            if let match = board.tasks.first(where: {
                $0.id.uuidString.lowercased().hasPrefix(needle.lowercased())
                    || $0.branch == needle
            }) {
                return match
            }
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        guard let context = GitContext.detect(in: cwd, git: GitCLI()) else { return nil }
        return board.tasks.first { $0.repoKey == context.repoKey && $0.branch == context.branch }
    }

    /// `cadence task name "Widget Dashboard"` - what agents are told to run.
    static func name(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: false) else {
            printError("no task found for this branch; run `cadence task track` first")
            return 1
        }
        guard let newName = arguments.value("name") ?? arguments.rest(from: 2),
              !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            printError("usage: cadence task name [--branch <branch>] <name>")
            return 2
        }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try file.mutate { board in
                guard let index = board.tasks.firstIndex(where: { $0.id == target.id }) else { return }
                board.tasks[index].name = trimmed
            }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        print("named \(target.branch): \(trimmed)")
        return 0
    }

    static func list(_ arguments: Arguments) -> Int32 {
        let board = BoardFile().read()
        let tasks = arguments.flag("all")
            ? board.tasks.sorted { $0.lastSeenAt > $1.lastSeenAt }
            : board.tasks.filter(BoardEngine.isVisible).sorted { $0.lastSeenAt > $1.lastSeenAt }

        if arguments.flag("json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(tasks) {
                print(String(decoding: data, as: UTF8.self))
            }
            return 0
        }

        guard !tasks.isEmpty else {
            print("no tasks")
            return 0
        }
        for task in tasks {
            let marker: String
            switch task.prState {
            case .none: marker = task.archivedAt == nil ? "*" : "-"
            case .draft: marker = "~"
            case .ready, .merged, .closed: marker = "-"
            }
            let pin = task.pinned ? " (pinned)" : ""
            print("\(marker) \(task.displayName)  [\(task.repoLabel)/\(task.branch)]\(pin)")
        }
        return 0
    }

    static func remove(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: true) else {
            printError("no matching task")
            return 1
        }
        do {
            try file.mutate { board in board.tasks.removeAll { $0.id == target.id } }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        print("removed \(target.displayName)")
        return 0
    }

    static func pin(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        guard let target = resolve(arguments, in: file.read(), allowPositional: true) else {
            printError("no matching task")
            return 1
        }
        let pinned = !arguments.flag("off")
        do {
            try file.mutate { board in
                guard let index = board.tasks.firstIndex(where: { $0.id == target.id }) else { return }
                board.tasks[index].pinned = pinned
            }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        print("\(pinned ? "pinned" : "unpinned") \(target.displayName)")
        return 0
    }
}
