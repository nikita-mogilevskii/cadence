import Foundation

/// What a task's state rail should say.
///
/// The rail is the widget's one scannable signal: reading down the leading edge
/// tells you the state of every branch without reading a word. The mapping is
/// here rather than in the view so it is covered by tests, and so both surfaces
/// cannot drift apart.
public enum TaskAccent: String, Equatable, Sendable {
    /// Being worked on, no pull request yet.
    case working
    /// Draft pull request open - still yours, not yet anyone else's problem.
    case review
    /// Ready or merged. Only ever visible when pinned.
    case done
    /// Closed without merging, or archived for any other reason.
    case dormant

    public static func accent(for task: BoardTask) -> TaskAccent {
        if task.archivedAt != nil {
            switch task.prState {
            case .ready, .merged: return .done
            default: return .dormant
            }
        }
        switch task.prState {
        case .draft: return .review
        case .ready, .merged: return .done
        case .closed: return .dormant
        case .none: return .working
        }
    }
}
