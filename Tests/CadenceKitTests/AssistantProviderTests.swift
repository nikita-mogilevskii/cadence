import Foundation
import Testing
@testable import CadenceKit

struct FakeAssistant: AssistantProvider {
    let name: String
    var result: Result<String, AssistantError>

    func respond(to prompt: String) throws -> String {
        switch result {
        case .success(let text): return text
        case .failure(let error): throw error
        }
    }
}

@Suite("AssistantProvider")
struct AssistantProviderTests {

    // MARK: rate-limit detection

    @Test func commonRateLimitPhrasesAreRecognised() {
        for text in ["You have hit your usage limit",
                     "Rate limit exceeded",
                     "429 Too Many Requests",
                     "quota exceeded for this account"] {
            #expect(AssistantOutput.isRateLimited(text), "not detected: \(text)")
        }
    }

    @Test func ordinaryOutputIsNotARateLimit() {
        #expect(AssistantOutput.isRateLimited("TRA-5501 has sat four days.") == false)
    }

    // MARK: fallback chain

    @Test func theFirstSuccessWins() throws {
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .success("from claude")),
            FakeAssistant(name: "devin", result: .success("from devin")),
        ])
        #expect(try chain.respond(to: "x") == "from claude")
    }

    @Test func aFailedPrimaryFallsThrough() throws {
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .failure(.commandFailed(1))),
            FakeAssistant(name: "devin", result: .success("from devin")),
        ])
        #expect(try chain.respond(to: "x") == "from devin")
    }

    @Test func aRateLimitedPrimaryFallsThrough() throws {
        // The exact case this exists for: hitting the Claude limit mid-afternoon
        // and carrying on with Devin.
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .success("Usage limit reached")),
            FakeAssistant(name: "devin", result: .success("from devin")),
        ])
        #expect(try chain.respond(to: "x") == "from devin")
    }

    @Test func anEmptyResponseFallsThrough() throws {
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .success("   ")),
            FakeAssistant(name: "devin", result: .success("from devin")),
        ])
        #expect(try chain.respond(to: "x") == "from devin")
    }

    @Test func everyProviderFailingThrows() {
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .failure(.commandFailed(1))),
            FakeAssistant(name: "devin", result: .failure(.timedOut)),
        ])
        #expect(throws: AssistantError.self) { try chain.respond(to: "x") }
    }

    @Test func anEmptyChainThrows() {
        #expect(throws: AssistantError.self) { try FallbackAssistant(chain: []).respond(to: "x") }
    }

    @Test func theChainReportsWhichProviderAnswered() throws {
        let chain = FallbackAssistant(chain: [
            FakeAssistant(name: "claude", result: .failure(.commandFailed(1))),
            FakeAssistant(name: "devin", result: .success("from devin")),
        ])
        _ = try chain.respond(to: "x")
        #expect(chain.lastProviderName == "devin")
    }
}
