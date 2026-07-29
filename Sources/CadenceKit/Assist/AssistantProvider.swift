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
    ///
    /// Deliberately generous: a false positive costs one fallback call, while a
    /// false negative puts "usage limit reached" on the widget as though it
    /// were advice.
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

        // Read on a worker: a chatty agent can fill the pipe buffer, and a
        // blocked write plus our own wait is a deadlock.
        let queue = DispatchQueue(label: "com.nikita.cadence.assistant.read")
        let collected = OutputBox()
        let done = DispatchSemaphore(value: 0)
        queue.async {
            collected.data = pipe.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }

        if done.wait(timeout: .now() + timeout) == .timedOut {
            // These tools spawn children of their own, so kill the group.
            kill(-process.processIdentifier, SIGKILL)
            process.terminate()
            throw AssistantError.timedOut
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw AssistantError.commandFailed(process.terminationStatus)
        }
        let text = String(decoding: collected.data, as: UTF8.self)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AssistantError.emptyResponse
        }
        return text
    }

    private final class OutputBox: @unchecked Sendable {
        var data = Data()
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
