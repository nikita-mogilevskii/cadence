import Foundation
import Testing
@testable import CadenceKit

@Suite("BranchCommandMatcher")
struct BranchCommandMatcherTests {

    @Test func theThreeBranchCreatingShapesMatch() {
        #expect(BranchCommandMatcher.createsBranch("git checkout -b TRA-1-alpha"))
        #expect(BranchCommandMatcher.createsBranch("git switch -c TRA-1-alpha"))
        #expect(BranchCommandMatcher.createsBranch("git worktree add -b TRA-1-alpha ../alpha"))
    }

    @Test func extraWhitespaceStillMatches() {
        #expect(BranchCommandMatcher.createsBranch("git   checkout   -b   TRA-1-alpha"))
        #expect(BranchCommandMatcher.createsBranch("  git checkout -b x  "))
    }

    @Test func aCompoundCommandMatches() {
        // Agents chain constantly.
        #expect(BranchCommandMatcher.createsBranch("git fetch && git checkout -b TRA-1-alpha"))
    }

    @Test func plainCheckoutsDoNotMatch() {
        #expect(BranchCommandMatcher.createsBranch("git checkout main") == false)
        #expect(BranchCommandMatcher.createsBranch("git switch main") == false)
        #expect(BranchCommandMatcher.createsBranch("git worktree list") == false)
    }

    @Test func unrelatedCommandsDoNotMatch() {
        #expect(BranchCommandMatcher.createsBranch("swift build") == false)
        #expect(BranchCommandMatcher.createsBranch("") == false)
    }

    @Test func nonGitCommandsMentioningTheFlagsDoNotMatch() {
        // Without the `git` guard, this would fire on anything using -b.
        #expect(BranchCommandMatcher.createsBranch("tar checkout -b something") == false)
        #expect(BranchCommandMatcher.createsBranch("echo 'switch -c'") == false)
    }
}
