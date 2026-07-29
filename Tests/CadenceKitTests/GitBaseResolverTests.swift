import Foundation
import Testing
@testable import CadenceKit

@Suite("GitBaseResolver")
struct GitBaseResolverTests {

    @Test func aResolvedSymbolicRefLeadsTheCandidates() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: "refs/remotes/origin/main")
        #expect(candidates.first == "origin/main")
    }

    @Test func aShortSymbolicRefIsAccepted() {
        #expect(GitBaseResolver.candidates(fromSymbolicRef: "origin/develop").first == "origin/develop")
    }

    @Test func fallbacksCoverTheUsualDefaults() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: nil)
        #expect(candidates == ["origin/main", "origin/master", "main", "master"])
    }

    @Test func theResolvedRefIsNotDuplicatedInTheFallbacks() {
        let candidates = GitBaseResolver.candidates(fromSymbolicRef: "refs/remotes/origin/main")
        #expect(candidates.filter { $0 == "origin/main" }.count == 1)
    }

    @Test func emptyOrWhitespaceRefsAreIgnored() {
        #expect(GitBaseResolver.candidates(fromSymbolicRef: "  ")
                == GitBaseResolver.candidates(fromSymbolicRef: nil))
    }
}
