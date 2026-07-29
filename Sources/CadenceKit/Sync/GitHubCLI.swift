import Foundation

public protocol PullRequestProbing: Sendable {
    /// Pull requests whose head is `branch`, in any state.
    func pullRequests(head branch: String, in directory: URL) throws -> [PullRequestRecord]
}

public struct GitHubCLI: PullRequestProbing {

    public enum GitHubError: Error, Equatable {
        case notInstalled
        case commandFailed(Int32)
    }

    private let executablePath: String

    public init(executablePath: String) {
        self.executablePath = executablePath
    }

    /// A GUI app launched from Finder does not inherit the login shell's PATH,
    /// so gh has to be found explicitly. The common install locations are tried
    /// before falling back to asking a login shell.
    public static func resolveExecutable() -> String? {
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh",
                          NSHomeDirectory() + "/.local/bin/gh"]
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return loginShellLookup("gh")
    }

    static func loginShellLookup(_ tool: String) -> String? {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-lc", "command -v \(tool)"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let path = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") ? path : nil
    }

    public func pullRequests(head branch: String, in directory: URL) throws -> [PullRequestRecord] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        // One call per task, never a fixed per-repo window: an active monorepo
        // opens enough pull requests in a day to push a branch out of any
        // window, and a miss reads as "no PR", which never archives.
        process.arguments = ["pr", "list",
                             "--head", branch,
                             "--state", "all",
                             "--limit", "10",
                             "--json", "number,headRefName,isDraft,state"]
        process.currentDirectoryURL = directory
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw GitHubError.commandFailed(process.terminationStatus)
        }
        return try JSONDecoder().decode([PullRequestRecord].self, from: data)
    }
}
