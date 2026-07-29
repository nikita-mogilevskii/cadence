import Foundation

/// Local git facts the board needs that gh cannot answer.
public protocol RepoProbing: Sendable {
    func localBranches(gitCommonDir: String) throws -> Set<String>
    func commitCount(branch: String, base: String, in directory: URL) throws -> Int
    func worktreePaths(gitCommonDir: String) throws -> [String]
    func defaultBase(in directory: URL) -> String?
    /// Recent commit subjects on a branch, newest first. Context for naming.
    func recentSubjects(branch: String, limit: Int, in directory: URL) throws -> [String]
}

public enum GitBaseResolver {

    /// Bases to try when counting how far a branch has moved, best first.
    ///
    /// The count has to be against the repository's default branch. Counting
    /// against remote-tracking refs instead would report zero for any branch
    /// whose commits have been pushed, and the abandoned rule would then
    /// archive live work.
    public static func candidates(fromSymbolicRef ref: String?) -> [String] {
        let fallbacks = ["origin/main", "origin/master", "main", "master"]
        guard let ref = ref?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ref.isEmpty else {
            return fallbacks
        }
        let short = ref.hasPrefix("refs/remotes/")
            ? String(ref.dropFirst("refs/remotes/".count))
            : ref
        return [short] + fallbacks.filter { $0 != short }
    }
}

public struct GitRepoProbe: RepoProbing {
    private let git: GitProbing

    public init(git: GitProbing = GitCLI()) {
        self.git = git
    }

    public func localBranches(gitCommonDir: String) throws -> Set<String> {
        let output = try git.run(["--git-dir", gitCommonDir, "for-each-ref",
                                  "--format=%(refname:short)", "refs/heads/"],
                                 in: URL(fileURLWithPath: gitCommonDir))
        return Set(output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })
    }

    public func commitCount(branch: String, base: String, in directory: URL) throws -> Int {
        let output = try git.run(["rev-list", "--count", branch, "^\(base)"], in: directory)
        return Int(output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    public func recentSubjects(branch: String, limit: Int, in directory: URL) throws -> [String] {
        let output = try git.run(["log", "--max-count=\(limit)", "--format=%s", branch],
                                 in: directory)
        return output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public func worktreePaths(gitCommonDir: String) throws -> [String] {
        let output = try git.run(["--git-dir", gitCommonDir, "worktree", "list", "--porcelain"],
                                 in: URL(fileURLWithPath: gitCommonDir))
        return output.split(separator: "\n")
            .filter { $0.hasPrefix("worktree ") }
            .map { String($0.dropFirst("worktree ".count)) }
    }

    /// The first base candidate that actually resolves in this repository.
    ///
    /// Trying them in turn matters: a repo with no origin/HEAD set still needs
    /// a usable base, and handing rev-list a ref that does not exist makes the
    /// commit count throw, which reads as "not measured" and quietly disables
    /// the abandoned rule.
    public func defaultBase(in directory: URL) -> String? {
        let ref = try? git.run(["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"],
                               in: directory)
        for candidate in GitBaseResolver.candidates(fromSymbolicRef: ref) {
            if (try? git.run(["rev-parse", "--verify", "--quiet", candidate], in: directory)) != nil {
                return candidate
            }
        }
        return nil
    }
}
