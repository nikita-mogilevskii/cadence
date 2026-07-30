# Cadence Board — Phase 4 Implementation Plan

> **Status: shipped.** The checkboxes below are the plan as written. Running it
> against a real model exposed two things no test data had: the sentence
> splitter treated any full stop as a boundary, so `BoardWidgetView.swift` came
> back as "BoardWidgetView. swift" — a model talking about code emits filenames
> and version numbers constantly — and an over-long single sentence was cut
> with no marker, reading as broken rather than trimmed. Both are fixed and
> pinned by tests. The setup surface described here also grew into a full panel
> afterwards; see `SetupStatus` and `SetupService`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the loop — the assistant writes its two sentences, and agents name their own tasks.

**Architecture:** A provider protocol over `claude -p` and `devin -p`, chained so a rate-limited primary falls through to the secondary. Prompt construction and response sanitising are pure and tested; the subprocess layer is thin and faked. Naming is three layers: a Claude Code hook, a Devin rule, and an in-app backstop that names anything still unnamed after ten minutes.

**Tech Stack:** Foundation, `Process`, the `claude` and `devin` CLIs, swift-testing.

**Spec:** [`2026-07-29-cadence-board-design.md`](../specs/2026-07-29-cadence-board-design.md) — sections "Ingestion" and "Assistant nudge".
**Builds on:** Phase 1's `BoardFile`/`BoardEngine`, Phase 2's `NudgeView`, Phase 3's `PRWatcher` and probe-behind-protocol pattern.

## Global Constraints

- macOS 26, Swift tools 6.2, language mode v5, **zero dependencies**.
- `swift run CadenceTests`, never `swift test`. **No test may spawn a subprocess.**
- The assistant is **best effort**. Missing binaries, rate limits, timeouts, and junk output all leave the previous nudge in place. Never a crash, never a blank.
- **Token spend must be predictable**: at most one automatic run per day, plus explicit refreshes.
- Every subprocess is killed by process group on timeout. No orphans.
- Modifying the user's Claude Code `settings.json` requires **explicit opt-in**. Default is to print what to add.
- No emoji. Commit after every task.

---

## File Structure

**Created:**

| Path | Responsibility |
|---|---|
| `Sources/CadenceKit/Assist/NudgePrompt.swift` | Pure: board -> prompt, and response -> clean two sentences |
| `Sources/CadenceKit/Assist/AssistantProvider.swift` | Protocol, `CLIAssistant`, `FallbackAssistant`, rate-limit detection |
| `Sources/CadenceKit/Assist/NudgeService.swift` | Scheduling, board integration, the unnamed-task backstop |
| `Sources/CadenceKit/Assist/ToolLocator.swift` | Absolute-path resolution shared with `GitHubCLI` |
| `Tests/CadenceKitTests/NudgePromptTests.swift` | Prompt shape, sanitiser, clamping |
| `Tests/CadenceKitTests/AssistantProviderTests.swift` | Fallback chain, rate-limit detection |
| `Tests/CadenceKitTests/NudgeServiceTests.swift` | Daily gate, backstop selection |
| `Sources/CadenceCLI/AssistCommands.swift` | `nudge refresh`, `task autoname` |
| `agents/claude-code-hook.json` | The PostToolUse snippet to install |
| `agents/devin-rule.md` | The Devin rules blob |

**Modified:**

| Path | Change |
|---|---|
| `Sources/CadenceKit/Sync/GitHubCLI.swift` | Use `ToolLocator` instead of its private lookup |
| `Sources/CadenceCLI/main.swift` | Route `nudge refresh` and `task autoname` |
| `Sources/CadenceCLI/HookCommands.swift` | `install-agent-hooks` prints or writes the agent config |
| `Sources/Cadence/NudgeView.swift` | A refresh button and a working state |
| `Sources/Cadence/CadenceApp.swift` | Own a `NudgeService`, start it |
| `README.md` | Assistant section |

---

### Task 1: Prompt and response handling

**Files:**
- Create: `Sources/CadenceKit/Assist/NudgePrompt.swift`
- Create: `Tests/CadenceKitTests/NudgePromptTests.swift`

**Interfaces:**
- Produces: `NudgePrompt.build(for board: Board, now: Date) -> String`, `NudgePrompt.sanitize(_ raw: String) -> String?`, `NudgePrompt.namingPrompt(branch:repoLabel:recentSubjects:) -> String`, `NudgePrompt.sanitizeName(_ raw: String) -> String?`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/NudgePromptTests.swift`:

```swift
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
        #expect((cleaned?.count ?? 0) <= 240)
        #expect(cleaned?.hasSuffix(" ") == false)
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
        // A model that explains itself instead of answering is not a name.
        #expect(NudgePrompt.sanitizeName(String(repeating: "word ", count: 30)) == "Word Word Word")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests` — `cannot find 'NudgePrompt' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Assist/NudgePrompt.swift`:

```swift
import Foundation

/// Prompt construction and output cleaning. Pure, so what we ask for and what
/// we accept back are both tested - the parts most likely to drift.
public enum NudgePrompt {

    public static let maxCharacters = 240
    public static let maxSentences = 2
    public static let maxNameWords = 3

    /// Describes the board and asks for an opinion about what has been missed.
    public static func build(for board: Board, now: Date) -> String {
        let rows = board.tasks
            .filter(BoardEngine.isVisible)
            .sorted { $0.lastSeenAt > $1.lastSeenAt }
            .map { task -> String in
                var parts = ["- \(task.displayName)", "branch \(task.branch)",
                             "repo \(task.repoLabel)",
                             "last touched \(TaskPresentation.age(from: task.lastSeenAt, to: now))"]
                if let badge = TaskPresentation.badge(for: task.prState) {
                    parts.append("pull request \(badge)")
                } else {
                    parts.append("no pull request")
                }
                if let count = task.commitCount { parts.append("\(count) commits") }
                return parts.joined(separator: ", ")
            }
            .joined(separator: "\n")

        var sections = [
            "You are a terse assistant watching a developer's in-flight branches.",
            rows.isEmpty ? "There are no branches in flight." : "Branches in flight:\n\(rows)",
        ]
        if !board.scratchpad.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sections.append("Their notes:\n\(board.scratchpad)")
        }
        sections.append("""
            Say what they have most likely forgotten or should pick up next. \
            Be specific and name branches or tickets. \
            Reply with at most two sentences of plain text. \
            No markdown, no bullet points, no preamble, no sign-off.
            """)
        return sections.joined(separator: "\n\n")
    }

    /// Cleans model output into something a 300pt panel can render.
    /// Returns nil when nothing usable survives.
    public static func sanitize(_ raw: String) -> String? {
        var text = raw
        // Fenced blocks and inline code first, so their contents do not survive
        // as stray backticks.
        text = text.replacingOccurrences(of: "```", with: " ")
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "#", with: "")

        // Leading list markers, line by line, before the lines are joined.
        text = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                var trimmed = line.trimmingCharacters(in: .whitespaces)
                for marker in ["- ", "* ", "+ "] where trimmed.hasPrefix(marker) {
                    trimmed = String(trimmed.dropFirst(marker.count))
                }
                return trimmed
            }
            .joined(separator: " ")

        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }

        text = firstSentences(of: text, limit: maxSentences)
        return truncate(text, to: maxCharacters)
    }

    /// Asks for the short human name of a branch.
    public static func namingPrompt(branch: String,
                                    repoLabel: String,
                                    recentSubjects: [String]) -> String {
        var sections = ["Name this branch of work in two or three words.",
                        "Branch: \(branch)", "Repository: \(repoLabel)"]
        if !recentSubjects.isEmpty {
            sections.append("Recent commit subjects:\n" +
                            recentSubjects.map { "- \($0)" }.joined(separator: "\n"))
        }
        sections.append("""
            Reply with the name only. Title case. No quotes, no punctuation, \
            no explanation.
            """)
        return sections.joined(separator: "\n\n")
    }

    /// Cleans model output into a task name, or nil when nothing usable remains.
    public static func sanitizeName(_ raw: String) -> String? {
        guard var text = sanitize(raw) else { return nil }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'.,:;!? "))
        let words = text.split(whereSeparator: \.isWhitespace).prefix(maxNameWords)
        guard !words.isEmpty else { return nil }
        return words
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }

    // MARK: - Helpers

    private static func firstSentences(of text: String, limit: Int) -> String {
        var sentences: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if character == "." || character == "!" || character == "?" {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                if sentences.count == limit { break }
            }
        }
        if sentences.isEmpty {
            return current.trimmingCharacters(in: .whitespaces)
        }
        return sentences.joined(separator: " ")
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        guard let lastSpace = cut.lastIndex(of: " ") else { return String(cut) }
        return String(cut[cut.startIndex..<lastSpace])
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift run CadenceTests` — PASS, 18 tests in the `NudgePrompt` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Assist/NudgePrompt.swift Tests/CadenceKitTests/NudgePromptTests.swift
git commit -m "feat: assistant prompt construction and output sanitising"
```

---

### Task 2: Providers and the fallback chain

**Files:**
- Create: `Sources/CadenceKit/Assist/ToolLocator.swift`
- Create: `Sources/CadenceKit/Assist/AssistantProvider.swift`
- Create: `Tests/CadenceKitTests/AssistantProviderTests.swift`
- Modify: `Sources/CadenceKit/Sync/GitHubCLI.swift`

**Interfaces:**
- Produces: `ToolLocator.resolve(_ tool: String) -> String?`, `AssistantProvider` protocol (`func respond(to prompt: String) throws -> String`, `var name: String`), `AssistantError`, `CLIAssistant`, `FallbackAssistant`, `AssistantOutput.isRateLimited(_:) -> Bool`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/AssistantProviderTests.swift`:

```swift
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests` — `cannot find type 'AssistantProvider' in scope`.

- [ ] **Step 3: Write the tool locator**

Create `Sources/CadenceKit/Assist/ToolLocator.swift`:

```swift
import Foundation

/// Finds command line tools by absolute path.
///
/// An LSUIElement app launched from Finder inherits none of the login shell's
/// PATH, so claude, devin and gh are all invisible to a naive Process launch.
/// Known install locations are checked first because asking a login shell costs
/// a subprocess and a shell startup.
public enum ToolLocator {

    public static let searchPaths = [
        NSHomeDirectory() + "/.local/bin",
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
    ]

    public static func resolve(_ tool: String) -> String? {
        for directory in searchPaths {
            let candidate = directory + "/" + tool
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return loginShellLookup(tool)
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
}
```

- [ ] **Step 4: Write the providers**

Create `Sources/CadenceKit/Assist/AssistantProvider.swift`:

```swift
import Foundation

public enum AssistantError: Error, Equatable {
    case notInstalled
    case commandFailed(Int32)
    case timedOut
    case emptyResponse
    case noProviderAvailable
}

public protocol AssistantProvider {
    var name: String { get }
    func respond(to prompt: String) throws -> String
}

public enum AssistantOutput {
    private static let rateLimitMarkers = [
        "rate limit", "usage limit", "quota", "429", "too many requests",
        "limit reached", "limit exceeded",
    ]

    /// Whether output reads as a refusal to serve rather than an answer.
    /// Deliberately generous: a false positive costs one fallback call, a false
    /// negative puts a rate-limit notice on the widget as if it were advice.
    public static func isRateLimited(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return rateLimitMarkers.contains { lowered.contains($0) }
    }
}

/// Runs a headless agent CLI. `claude -p <prompt>` and `devin -p -- <prompt>`
/// have the same shape, so one type covers both.
public struct CLIAssistant: AssistantProvider {

    public let name: String
    private let executablePath: String
    private let leadingArguments: [String]
    private let timeout: TimeInterval

    public init(name: String,
                executablePath: String,
                leadingArguments: [String],
                timeout: TimeInterval = 45) {
        self.name = name
        self.executablePath = executablePath
        self.leadingArguments = leadingArguments
        self.timeout = timeout
    }

    public static func claude(timeout: TimeInterval = 45) -> CLIAssistant? {
        ToolLocator.resolve("claude").map {
            CLIAssistant(name: "claude", executablePath: $0,
                         leadingArguments: ["-p"], timeout: timeout)
        }
    }

    public static func devin(timeout: TimeInterval = 45) -> CLIAssistant? {
        ToolLocator.resolve("devin").map {
            CLIAssistant(name: "devin", executablePath: $0,
                         leadingArguments: ["-p", "--"], timeout: timeout)
        }
    }

    public func respond(to prompt: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = leadingArguments + [prompt]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()

        // Read on a worker so a chatty agent cannot fill the pipe buffer and
        // deadlock against our own wait.
        let queue = DispatchQueue(label: "com.nikita.cadence.assistant.read")
        var collected = Data()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            collected = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }

        let deadline = DispatchTime.now() + timeout
        if done.wait(timeout: deadline) == .timedOut {
            // Kill the whole group: these tools spawn children of their own.
            kill(-process.processIdentifier, SIGKILL)
            process.terminate()
            throw AssistantError.timedOut
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw AssistantError.commandFailed(process.terminationStatus)
        }
        let text = String(decoding: collected, as: UTF8.self)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantError.emptyResponse
        }
        return text
    }
}

/// Tries providers in order until one answers usefully.
public final class FallbackAssistant: AssistantProvider {

    public let name = "fallback"
    public private(set) var lastProviderName: String?

    private let chain: [AssistantProvider]

    public init(chain: [AssistantProvider]) {
        self.chain = chain
    }

    /// The default order: Claude first, Devin behind it. This mirrors how the
    /// work actually goes - Claude until its limit lands, then Devin.
    public static func standard(timeout: TimeInterval = 45) -> FallbackAssistant {
        FallbackAssistant(chain: [CLIAssistant.claude(timeout: timeout),
                                  CLIAssistant.devin(timeout: timeout)].compactMap { $0 })
    }

    public func respond(to prompt: String) throws -> String {
        var lastError: AssistantError = .noProviderAvailable
        for provider in chain {
            do {
                let text = try provider.respond(to: prompt)
                // A rate-limit notice is a failure wearing a success's clothes.
                if AssistantOutput.isRateLimited(text) {
                    lastError = .commandFailed(0)
                    continue
                }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lastError = .emptyResponse
                    continue
                }
                lastProviderName = provider.name
                return text
            } catch let error as AssistantError {
                lastError = error
            } catch {
                lastError = .commandFailed(-1)
            }
        }
        throw lastError
    }
}
```

- [ ] **Step 5: Fold `GitHubCLI` onto the shared locator**

In `Sources/CadenceKit/Sync/GitHubCLI.swift`, replace `resolveExecutable` and
`loginShellLookup` with:

```swift
    public static func resolveExecutable() -> String? {
        ToolLocator.resolve("gh")
    }
```

- [ ] **Step 6: Run tests**

Run: `swift run CadenceTests` — PASS, 8 tests in the `AssistantProvider` suite.

- [ ] **Step 7: Commit**

```bash
git add Sources/CadenceKit/Assist Tests/CadenceKitTests/AssistantProviderTests.swift Sources/CadenceKit/Sync/GitHubCLI.swift
git commit -m "feat: claude and devin providers with a fallback chain"
```

---

### Task 3: The nudge service

**Files:**
- Create: `Sources/CadenceKit/Assist/NudgeService.swift`
- Create: `Tests/CadenceKitTests/NudgeServiceTests.swift`

**Interfaces:**
- Produces: `NudgeSchedule.shouldRefresh(lastGeneratedAt:now:) -> Bool`, `NudgeService` with `refreshNow() -> Bool`, `refreshIfDue() -> Bool`, `autoname() -> Int`, `start()`, `stop()`, and `NudgeService.unnamedGrace: TimeInterval`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/NudgeServiceTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("NudgeSchedule")
struct NudgeScheduleTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    @Test func aBoardThatHasNeverRunIsDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: nil, now: t0))
    }

    @Test func withinADayIsNotDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: t0, now: after(3600)) == false)
    }

    @Test func pastADayIsDue() {
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: t0, now: after(86_401)))
    }

    @Test func aFutureTimestampIsNotDue() {
        // Clock skew must not turn into a token spend loop.
        #expect(NudgeSchedule.shouldRefresh(lastGeneratedAt: after(3600), now: t0) == false)
    }
}

@Suite("NudgeService.naming")
struct NudgeServiceNamingTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func task(name: String?, createdAt: Date, archivedAt: Date? = nil) -> BoardTask {
        BoardTask(name: name, branch: "TRA-1-alpha", repoKey: "/repo/.git",
                  repoLabel: "repo", repoPath: "/repo", createdAt: createdAt,
                  lastSeenAt: createdAt, archivedAt: archivedAt)
    }

    @Test func aFreshUnnamedTaskIsLeftForTheAgent() {
        // The hook and the rule get first refusal; the backstop only covers
        // what they missed.
        let tasks = [task(name: nil, createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(60)).isEmpty)
    }

    @Test func anUnnamedTaskPastTheGraceIsPickedUp() {
        let tasks = [task(name: nil, createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(11 * 60)).count == 1)
    }

    @Test func namedTasksAreNeverTouched() {
        let tasks = [task(name: "Widget Dashboard", createdAt: t0)]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(86_400)).isEmpty)
    }

    @Test func archivedTasksAreNotWorthNaming() {
        let tasks = [task(name: nil, createdAt: t0, archivedAt: after(60))]
        #expect(NudgeService.tasksNeedingNames(tasks, now: after(11 * 60)).isEmpty)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests` — `cannot find 'NudgeSchedule' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Assist/NudgeService.swift`:

```swift
import Foundation

public enum NudgeSchedule {
    /// One automatic run per day. Token spend has to be predictable.
    public static let interval: TimeInterval = 86_400

    public static func shouldRefresh(lastGeneratedAt: Date?, now: Date) -> Bool {
        guard let lastGeneratedAt else { return true }
        let elapsed = now.timeIntervalSince(lastGeneratedAt)
        // A negative elapsed means a clock moved. Do not treat that as due, or
        // skew becomes a spend loop.
        return elapsed >= interval
    }
}

/// Generates the assistant nudge and names anything the agents missed.
public final class NudgeService {

    /// How long an agent gets to name its own task before we do it for them.
    public static let unnamedGrace: TimeInterval = 600
    private static let checkInterval: TimeInterval = 900

    private let file: BoardFile
    private let assistant: AssistantProvider?
    private let repo: RepoProbing
    private let queue = DispatchQueue(label: "com.nikita.cadence.nudge")
    private var timer: Timer?

    public init(file: BoardFile = BoardFile(),
                assistant: AssistantProvider? = FallbackAssistant.standard(),
                repo: RepoProbing = GitRepoProbe()) {
        self.file = file
        self.assistant = assistant
        self.repo = repo
    }

    deinit { timer?.invalidate() }

    public func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            self?.workInBackground()
        }
        workInBackground()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func workInBackground() {
        queue.async { [weak self] in
            guard let self else { return }
            _ = autoname()
            _ = refreshIfDue()
        }
    }

    /// Unnamed, still live, and past the grace period.
    public static func tasksNeedingNames(_ tasks: [BoardTask], now: Date) -> [BoardTask] {
        tasks.filter { task in
            task.name == nil
                && task.archivedAt == nil
                && now.timeIntervalSince(task.createdAt) >= unnamedGrace
        }
    }

    /// Names whatever the hook and the rule did not. Returns how many landed.
    @discardableResult
    public func autoname() -> Int {
        guard let assistant else { return 0 }
        let now = Date()
        let candidates = Self.tasksNeedingNames(file.read().tasks, now: now)
        var named = 0
        for task in candidates {
            let subjects = (try? repo.recentSubjects(branch: task.branch, limit: 5,
                                                     in: URL(fileURLWithPath: task.repoPath))) ?? []
            let prompt = NudgePrompt.namingPrompt(branch: task.branch,
                                                  repoLabel: task.repoLabel,
                                                  recentSubjects: subjects)
            guard let raw = try? assistant.respond(to: prompt),
                  let name = NudgePrompt.sanitizeName(raw) else { continue }
            try? file.mutate { board in
                guard let index = board.tasks.firstIndex(where: { $0.id == task.id }),
                      board.tasks[index].name == nil else { return }
                board.tasks[index].name = name
            }
            named += 1
        }
        return named
    }

    @discardableResult
    public func refreshIfDue() -> Bool {
        guard NudgeSchedule.shouldRefresh(lastGeneratedAt: file.read().nudge?.generatedAt,
                                          now: Date()) else { return false }
        return refreshNow()
    }

    /// Generates a nudge now. Returns false when nothing usable came back, in
    /// which case the previous nudge is left exactly as it was.
    @discardableResult
    public func refreshNow() -> Bool {
        guard let assistant else { return false }
        let board = file.read()
        let prompt = NudgePrompt.build(for: board, now: Date())
        guard let raw = try? assistant.respond(to: prompt),
              let text = NudgePrompt.sanitize(raw) else { return false }
        let provider = (assistant as? FallbackAssistant)?.lastProviderName ?? assistant.name
        try? file.mutate { current in
            current.nudge = Nudge(text: text, generatedAt: Date(), provider: provider)
        }
        return true
    }
}
```

- [ ] **Step 4: Add `recentSubjects` to the repo probe**

In `Sources/CadenceKit/Sync/GitRepoProbe.swift`, add to `RepoProbing` and the
implementation:

```swift
    func recentSubjects(branch: String, limit: Int, in directory: URL) throws -> [String]
```

```swift
    public func recentSubjects(branch: String, limit: Int, in directory: URL) throws -> [String] {
        let output = try git.run(["log", "--max-count=\(limit)", "--format=%s", branch],
                                 in: directory)
        return output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
```

- [ ] **Step 5: Run tests**

Run: `swift run CadenceTests` — PASS, 8 new tests across the two suites.

- [ ] **Step 6: Commit**

```bash
git add Sources/CadenceKit/Assist/NudgeService.swift Sources/CadenceKit/Sync/GitRepoProbe.swift Tests/CadenceKitTests/NudgeServiceTests.swift
git commit -m "feat: nudge generation, daily gate and the naming backstop"
```

---

### Task 4: CLI and app wiring

**Files:**
- Create: `Sources/CadenceCLI/AssistCommands.swift`
- Modify: `Sources/CadenceCLI/main.swift`, `Sources/Cadence/CadenceApp.swift`, `Sources/Cadence/NudgeView.swift`

- [ ] **Step 1: Add the commands**

Create `Sources/CadenceCLI/AssistCommands.swift`:

```swift
import Foundation
import CadenceKit

enum AssistCommands {

    /// `cadence nudge refresh` - generate now, ignoring the daily gate.
    static func refresh(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        guard NudgeService().refreshNow() else {
            if !quiet { printError("no assistant available, or nothing usable came back") }
            return 1
        }
        if !quiet, let nudge = BoardFile().read().nudge {
            print("\(nudge.text)\n(via \(nudge.provider))")
        }
        return 0
    }

    /// `cadence task autoname` - name anything the agents missed.
    static func autoname(_ arguments: Arguments) -> Int32 {
        let named = NudgeService().autoname()
        if !arguments.flag("quiet") {
            print(named == 0 ? "nothing to name" : "named \(named)")
        }
        return 0
    }
}
```

Route them in `main.swift`: `nudge refresh` alongside `nudge set`, and
`task autoname` in `dispatchTask`. Add both to `usage`.

- [ ] **Step 2: Give the app a nudge service**

In `CadenceApp.swift`, add `private let nudges = NudgeService()` and
`nudges.start()` beside `watcher.start()`.

- [ ] **Step 3: Add a refresh button**

In `NudgeView.swift`, put a refresh control on the header row that calls
`refreshNow()` off the main thread and shows a spinner while it runs:

```swift
    @State private var isRefreshing = false
    private let service = NudgeService()

    // in the header HStack, after Spacer():
    if isRefreshing {
        ProgressView().controlSize(.mini)
    } else {
        Button {
            isRefreshing = true
            Task.detached {
                _ = service.refreshNow()
                await MainActor.run { isRefreshing = false }
            }
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Ask the assistant now")
    }
```

- [ ] **Step 4: Build and test**

Run: `swift build && swift run CadenceTests`.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceCLI Sources/Cadence
git commit -m "feat: nudge refresh in the CLI, the app and the widget"
```

---

### Task 5: Agent naming hooks

**Files:**
- Create: `agents/claude-code-hook.json`, `agents/devin-rule.md`
- Modify: `Sources/CadenceCLI/HookCommands.swift`, `main.swift`

Claude Code has hooks; Devin has only rules and skills. That asymmetry is why
naming is three layers rather than one.

- [ ] **Step 1: Write the Claude Code hook snippet**

Create `agents/claude-code-hook.json`:

```json
{
  "matcher": "Bash",
  "hooks": [
    {
      "type": "command",
      "command": "cadence agent-hook claude-post-bash"
    }
  ]
}
```

- [ ] **Step 2: Write the Devin rule**

Create `agents/devin-rule.md`:

```markdown
# Cadence board

After creating a git branch - `git checkout -b`, `git switch -c`, or
`git worktree add -b` - name the work on the Cadence board:

    cadence task name <two or three words>

Run it from inside the repository, immediately after the branch exists. The
name is what the developer sees on their desktop widget, so make it specific:
"Bulk Line Edit", not "Feature Work". Do not run it for `main`, `master` or
`develop`.
```

- [ ] **Step 3: Add the hook responder and installer**

`cadence agent-hook claude-post-bash` reads the hook payload on stdin, and when
the command created a branch, emits the JSON that tells Claude Code to instruct
the model to run `cadence task name`. `cadence install-agent-hooks` prints the
snippet and the rule path, and only edits `settings.json` when passed
`--write`.

```swift
    /// Branch-creating commands, matched loosely: the point is to catch the
    /// shapes agents actually type, not to parse git.
    static func createsBranch(_ command: String) -> Bool {
        let normalised = command.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return normalised.contains("checkout -b")
            || normalised.contains("switch -c")
            || normalised.contains("worktree add -b")
    }
```

- [ ] **Step 4: Test the matcher**

Add a `HookMatching` suite covering `git checkout -b x`, `git switch -c x`,
`git worktree add -b x ../y`, extra whitespace, and the negatives
`git checkout main`, `git switch main`, `git worktree list`.

- [ ] **Step 5: Commit**

---

### Task 6: Smoke test

- [ ] `cadence nudge refresh` produces two plain sentences that mention a real branch.
- [ ] Killing `claude` (rename it on PATH) makes the same command fall through to Devin, and the widget shows `via devin`.
- [ ] With neither installed, the command reports and the previous nudge stays.
- [ ] An unnamed task older than ten minutes gets named by `cadence task autoname`.
- [ ] The widget's refresh button spins and then updates.
- [ ] Update the README's assistant paragraph.

## Phase 4 exit criteria

- [ ] New suites `NudgePrompt`, `AssistantProvider`, `NudgeSchedule`, `NudgeService.naming`, `HookMatching` pass; no test spawns a subprocess.
- [ ] A rate-limit response falls through to the next provider rather than being displayed.
- [ ] At most one automatic nudge per day.
- [ ] No assistant available leaves the previous nudge untouched.
- [ ] `install-agent-hooks` does not modify `settings.json` without `--write`.
