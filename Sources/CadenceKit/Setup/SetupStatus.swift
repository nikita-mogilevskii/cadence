import Foundation

/// The four things that have to be true for the board to fill itself.
///
/// Each is separately detectable and separately fixable, because a half-set-up
/// install is the normal state - people stop partway, or a path moves - and
/// "something is wrong" is a useless thing to tell someone.
public enum SetupStep: String, CaseIterable, Sendable {
    /// `cadence` reachable on PATH, so hooks and agents can call it.
    case cli
    /// Global core.hooksPath points at ours, so branches register themselves.
    case gitHooks
    /// The naming instruction is in the global agent instructions.
    case agentRule
    /// gh is installed, so pull request state can be read.
    case pullRequests
    /// claude or devin is installed, so the assistant can answer.
    case assistant

    public var title: String {
        switch self {
        case .cli: return "Command line tool"
        case .gitHooks: return "Git hooks"
        case .agentRule: return "Agent naming"
        case .pullRequests: return "Pull request state"
        case .assistant: return "Assistant"
        }
    }

    /// What this step buys, in the user's terms - not the system's.
    public var detail: String {
        switch self {
        case .cli:
            return "Puts cadence on your PATH, which is how agents reach it."
        case .gitHooks:
            return "Every branch you check out appears on the board, in any repository."
        case .agentRule:
            return "Claude and Devin name their own branches in two or three words."
        case .pullRequests:
            return "Finished work leaves the board on its own. Needs the gh command."
        case .assistant:
            return "A daily read on what you have forgotten, from claude or devin."
        }
    }

    /// Whether the board still works without it.
    public var isRequired: Bool {
        switch self {
        case .cli, .gitHooks: return true
        case .agentRule, .pullRequests, .assistant: return false
        }
    }

    public var actionTitle: String {
        switch self {
        case .cli: return "Link it"
        case .gitHooks: return "Install"
        case .agentRule: return "Add rule"
        case .pullRequests, .assistant: return "Check again"
        }
    }

    /// Steps Cadence cannot do on the user's behalf - they need a tool
    /// installed that is not ours to install.
    public var isSelfServe: Bool {
        switch self {
        case .cli, .gitHooks, .agentRule: return true
        case .pullRequests, .assistant: return false
        }
    }

    /// Shown when the step cannot be automated.
    public var manualHint: String? {
        switch self {
        case .pullRequests: return "brew install gh, then gh auth login"
        case .assistant: return "Install Claude Code or the Devin CLI"
        default: return nil
        }
    }
}

/// Which steps are done, and what to say about it.
public struct SetupStatus: Equatable, Sendable {
    public let completed: Set<SetupStep>

    public init(completed: Set<SetupStep>) {
        self.completed = completed
    }

    public func isDone(_ step: SetupStep) -> Bool { completed.contains(step) }

    /// Everything that matters is done. The optional steps are genuinely
    /// optional - a board that fills itself but has no assistant is finished,
    /// not broken.
    public var isUsable: Bool {
        SetupStep.allCases.filter(\.isRequired).allSatisfy(completed.contains)
    }

    public var isComplete: Bool {
        completed.count == SetupStep.allCases.count
    }

    /// The next thing worth doing: required steps first, then the rest, in
    /// declaration order. nil when there is nothing left.
    public var nextStep: SetupStep? {
        SetupStep.allCases.first { $0.isRequired && !completed.contains($0) }
            ?? SetupStep.allCases.first { !completed.contains($0) }
    }

    /// Headline for the setup surface. States the situation, never apologises.
    public var summary: String {
        if isComplete { return "Cadence is set up." }
        if isUsable {
            let left = SetupStep.allCases.filter { !completed.contains($0) }.count
            return "Ready. \(left) optional step\(left == 1 ? "" : "s") left."
        }
        return "Two minutes to set up."
    }

    public static let none = SetupStatus(completed: [])
}
