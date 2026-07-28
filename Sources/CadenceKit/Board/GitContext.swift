import Foundation

/// Everything the board needs to know about the repository it was invoked in.
public protocol GitProbing: Sendable {
    func run(_ arguments: [String], in directory: URL) throws -> String
}

public struct GitCLI: GitProbing {
    public init() {}

    public func run(_ arguments: [String], in directory: URL) throws -> String {
        let process = Process()
        // Absolute path: hooks fired by GUI git clients do not inherit a useful PATH.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw GitContext.GitError.commandFailed(arguments.joined(separator: " "))
        }
        return String(decoding: data, as: UTF8.self)
    }
}

public struct GitContext: Equatable, Sendable {
    public enum GitError: Error, Equatable {
        case commandFailed(String)
    }

    public let branch: String
    public let repoKey: String      // git common dir, shared by every worktree
    public let repoLabel: String    // container directory name, for display
    public let repoPath: String     // this worktree's root

    public init(branch: String, repoKey: String, repoLabel: String, repoPath: String) {
        self.branch = branch
        self.repoKey = repoKey
        self.repoLabel = repoLabel
        self.repoPath = repoPath
    }

    /// One rev-parse call, not three. This runs inside post-checkout, where the
    /// budget is a fraction of a checkout: three sequential Process launches is
    /// most of it, one is not. rev-parse emits the answers in argument order.
    static let probeArguments = ["rev-parse",
                                 "--path-format=absolute",
                                 "--git-common-dir",
                                 "--show-toplevel",
                                 "--abbrev-ref", "HEAD"]

    /// nil when `directory` is not a repository, HEAD is detached, or the
    /// repository has no commits yet.
    ///
    /// The unborn-branch case matters: `git init` followed by `git switch -c`
    /// in the wrong directory is a real and frequent mistake, and rev-parse
    /// exits non-zero on an unborn HEAD. Relying on that keeps a stray repo out
    /// of the board rather than adding a task nobody can explain.
    public static func detect(in directory: URL, git: GitProbing) -> GitContext? {
        guard let raw = try? git.run(probeArguments, in: directory) else { return nil }
        let lines = raw
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard lines.count == 3 else { return nil }

        let commonDir = lines[0]
        let topLevel = lines[1]
        let branch = lines[2]
        guard branch != "HEAD" else { return nil }   // detached

        // The common dir is <container>/.git or <container>/.bare, so its parent
        // names the repository in both the plain and the multi-worktree layouts.
        let label = URL(fileURLWithPath: commonDir).deletingLastPathComponent().lastPathComponent

        return GitContext(branch: branch, repoKey: commonDir,
                          repoLabel: label, repoPath: topLevel)
    }
}
