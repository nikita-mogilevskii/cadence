import Foundation
import Testing
@testable import CadenceKit

/// Canned git output, so no test spawns a subprocess.
/// `output == nil` models a non-zero exit.
struct FakeGit: GitProbing {
    var output: String?

    func run(_ arguments: [String], in directory: URL) throws -> String {
        guard let output else {
            throw GitContext.GitError.commandFailed(arguments.joined(separator: " "))
        }
        return output
    }
}

@Suite("GitContext")
struct GitContextTests {

    let cwd = URL(fileURLWithPath: "/Users/dev/tradify/cadence")

    /// rev-parse prints in argument order: common dir, top level, branch.
    func git(branch: String, commonDir: String, topLevel: String) -> FakeGit {
        FakeGit(output: "\(commonDir)\n\(topLevel)\n\(branch)\n")
    }

    @Test func detectsBranchAndRepoInAPlainCheckout() {
        let context = GitContext.detect(in: cwd, git: git(
            branch: "TRA-1234-widget",
            commonDir: "/Users/dev/tradify/cadence/.git",
            topLevel: "/Users/dev/tradify/cadence"))
        #expect(context?.branch == "TRA-1234-widget")
        #expect(context?.repoKey == "/Users/dev/tradify/cadence/.git")
        #expect(context?.repoLabel == "cadence")
        #expect(context?.repoPath == "/Users/dev/tradify/cadence")
    }

    @Test func worktreesShareOneRepoKeyAndLabel() {
        let mainWorktree = GitContext.detect(in: cwd, git: git(
            branch: "main",
            commonDir: "/Users/dev/tradify/web-platform/.bare",
            topLevel: "/Users/dev/tradify/web-platform/main"))
        let featureWorktree = GitContext.detect(in: cwd, git: git(
            branch: "TRA-1-alpha",
            commonDir: "/Users/dev/tradify/web-platform/.bare",
            topLevel: "/Users/dev/tradify/web-platform/alpha"))
        #expect(mainWorktree?.repoKey == featureWorktree?.repoKey)
        #expect(featureWorktree?.repoLabel == "web-platform")
        #expect(featureWorktree?.repoPath == "/Users/dev/tradify/web-platform/alpha")
    }

    @Test func detachedHeadYieldsNoContext() {
        let context = GitContext.detect(in: cwd, git: git(
            branch: "HEAD",
            commonDir: "/Users/dev/tradify/cadence/.git",
            topLevel: "/Users/dev/tradify/cadence"))
        #expect(context == nil)
    }

    @Test func nonRepositoryYieldsNoContext() {
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: nil)) == nil)
    }

    @Test func repositoryWithNoCommitsYieldsNoContext() {
        // `git init` then `git switch -c` in the wrong directory is a real
        // mistake. rev-parse exits non-zero on an unborn HEAD, which is what
        // keeps a stray repo off the board. Guard it so a future refactor to
        // `symbolic-ref` (which succeeds on unborn) cannot silently break it.
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: nil)) == nil)
    }

    @Test func partialGitOutputYieldsNoContext() {
        #expect(GitContext.detect(in: cwd, git: FakeGit(output: "/repo/.git\n")) == nil)
    }

    @Test func trailingWhitespaceInGitOutputIsTrimmed() {
        let context = GitContext.detect(in: cwd,
                                        git: FakeGit(output: " /repo/.git \n /repo \n TRA-1-alpha \n"))
        #expect(context?.branch == "TRA-1-alpha")
        #expect(context?.repoKey == "/repo/.git")
    }

    @Test func detectIsASingleGitInvocation() {
        // The hook budget is a fraction of a checkout, and Process launches are
        // the expensive part. rev-parse answers all three in one call.
        final class CountingGit: GitProbing, @unchecked Sendable {
            private(set) var calls = 0
            func run(_ arguments: [String], in directory: URL) throws -> String {
                calls += 1
                return "/repo/.git\n/repo\nTRA-1-alpha\n"
            }
        }
        let counting = CountingGit()
        _ = GitContext.detect(in: cwd, git: counting)
        #expect(counting.calls == 1)
    }
}
