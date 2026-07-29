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
    /// so gh has to be found explicitly. Shared with the assistant providers,
    /// which have exactly the same problem.
    public static func resolveExecutable() -> String? {
        ToolLocator.resolve("gh")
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
