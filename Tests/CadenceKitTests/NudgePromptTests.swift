import Foundation
import Testing
@testable import CadenceKit

@Suite("NudgePrompt")
struct NudgePromptTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func later(_ days: Double) -> Date { t0.addingTimeInterval(days * 86_400) }

    func task(_ branch: String, name: String? = nil, prState: PRState = .none,
              ticket: String? = nil, lastSeen: Date? = nil) -> BoardTask {
        BoardTask(name: name, branch: branch, repoKey: "/repo/.git", repoLabel: "cadence",
                  repoPath: "/repo", ticket: ticket, createdAt: t0,
                  lastSeenAt: lastSeen ?? t0, prState: prState)
    }

    // MARK: build

    @Test func thePromptCarriesEveryVisibleTask() {
        let board = Board(tasks: [task("a", name: "Widget Dashboard"),
                                  task("b", name: "Session Bridge")])
        let prompt = NudgePrompt.build(for: board, now: later(1))
        #expect(prompt.contains("Widget Dashboard"))
        #expect(prompt.contains("Session Bridge"))
    }

    @Test func thePromptOmitsArchivedTasks() {
        var archived = task("gone", name: "Shipped Thing")
        archived.archivedAt = t0
        let board = Board(tasks: [task("a", name: "Live Thing"), archived])
        let prompt = NudgePrompt.build(for: board, now: later(1))
        #expect(prompt.contains("Live Thing"))
        #expect(prompt.contains("Shipped Thing") == false)
    }

    @Test func thePromptStatesTheTwoSentenceLimit() {
        let prompt = NudgePrompt.build(for: Board(tasks: [task("a")]), now: later(1))
        #expect(prompt.lowercased().contains("two sentences"))
        #expect(prompt.lowercased().contains("no markdown"))
    }

    @Test func thePromptIncludesAgesAndPullRequestState() {
        let board = Board(tasks: [task("a", name: "Old Work",
                                       prState: .draft(number: 3), lastSeen: t0)])
        let prompt = NudgePrompt.build(for: board, now: later(4))
        #expect(prompt.contains("4d"))
        #expect(prompt.contains("draft"))
    }

    @Test func thePromptIncludesTheScratchpadWhenPresent() {
        var board = Board(tasks: [task("a")])
        board.scratchpad = "ping Dan re QA env"
        #expect(NudgePrompt.build(for: board, now: later(1)).contains("ping Dan re QA env"))
    }

    @Test func anEmptyBoardStillProducesAUsablePrompt() {
        let prompt = NudgePrompt.build(for: Board(), now: t0)
        #expect(prompt.isEmpty == false)
        #expect(prompt.lowercased().contains("two sentences"))
    }

    // MARK: sanitize

    @Test func plainTwoSentenceOutputPassesThrough() {
        let raw = "TRA-5501 has sat four days. Session Bridge is waiting on Dan."
        #expect(NudgePrompt.sanitize(raw) == raw)
    }

    @Test func markdownIsStripped() {
        let cleaned = NudgePrompt.sanitize("**TRA-5501** has sat four days. See `main`.")
        #expect(cleaned == "TRA-5501 has sat four days. See main.")
    }

    @Test func leadingBulletsAndHeadingsAreStripped() {
        #expect(NudgePrompt.sanitize("- One thing happened.") == "One thing happened.")
        #expect(NudgePrompt.sanitize("## Summary\nOne thing happened.") == "Summary One thing happened.")
    }

    @Test func outputIsClampedToTwoSentences() {
        let cleaned = NudgePrompt.sanitize("One. Two. Three. Four.")
        #expect(cleaned == "One. Two.")
    }

    @Test func questionAndExclamationCountAsSentenceEnds() {
        #expect(NudgePrompt.sanitize("Did you push? Yes you did! And more.")
                == "Did you push? Yes you did!")
    }

    @Test func aFullStopInsideAFilenameIsNotASentenceEnd() {
        // Caught live: real output said "uncommitted work sits in
        // BoardWidgetView.swift" and came back as "BoardWidgetView. swift".
        let raw = "Work sits in BoardWidgetView.swift and CadenceApp.swift. Open a PR. Third."
        #expect(NudgePrompt.sanitize(raw)
                == "Work sits in BoardWidgetView.swift and CadenceApp.swift. Open a PR.")
    }

    @Test func aDecimalNumberIsNotASentenceEnd() {
        #expect(NudgePrompt.sanitize("Version 1.2 shipped. Next up is 3.4. Then more.")
                == "Version 1.2 shipped. Next up is 3.4.")
    }

    @Test func whitespaceAndNewlinesCollapse() {
        #expect(NudgePrompt.sanitize("One   thing.\n\nTwo   things.") == "One thing. Two things.")
    }

    @Test func emptyOrWhitespaceOutputIsRejected() {
        #expect(NudgePrompt.sanitize("") == nil)
        #expect(NudgePrompt.sanitize("   \n  ") == nil)
    }

    @Test func veryLongOutputIsTruncatedOnAWordBoundary() {
        let long = String(repeating: "word ", count: 200) + "."
        let cleaned = NudgePrompt.sanitize(long)
        #expect((cleaned?.count ?? 0) <= NudgePrompt.maxCharacters)
        #expect(cleaned?.hasSuffix(" ") == false)
        // Marked, so a trimmed sentence does not read as a broken one.
        #expect(cleaned?.hasSuffix("\u{2026}") == true)
    }

    @Test func outputThatFitsIsNotMarkedAsTruncated() {
        #expect(NudgePrompt.sanitize("Short enough.")?.hasSuffix("\u{2026}") == false)
    }

    // MARK: naming

    @Test func theNamingPromptAsksForTwoOrThreeWords() {
        let prompt = NudgePrompt.namingPrompt(branch: "TRA-1234-bulk-line-edit",
                                              repoLabel: "cadence",
                                              recentSubjects: ["TRA-1234: grid"])
        #expect(prompt.contains("TRA-1234-bulk-line-edit"))
        #expect(prompt.contains("cadence"))
        #expect(prompt.contains("TRA-1234: grid"))
        #expect(prompt.lowercased().contains("two or three words"))
    }

    @Test func aNameIsTrimmedStrippedAndClampedToThreeWords() {
        #expect(NudgePrompt.sanitizeName("  **Bulk Line Edit**  ") == "Bulk Line Edit")
        #expect(NudgePrompt.sanitizeName("One Two Three Four Five") == "One Two Three")
    }

    @Test func aNameLosesTrailingPunctuationAndQuotes() {
        #expect(NudgePrompt.sanitizeName("\"Bulk Line Edit\".") == "Bulk Line Edit")
    }

    @Test func junkNamesAreRejected() {
        #expect(NudgePrompt.sanitizeName("") == nil)
        #expect(NudgePrompt.sanitizeName("   ") == nil)
    }

    @Test func aRamblingAnswerIsStillClampedToAName() {
        // A model that explains itself instead of answering must not put a
        // paragraph on a 300pt row.
        #expect(NudgePrompt.sanitizeName(String(repeating: "word ", count: 30)) == "Word Word Word")
    }
}
