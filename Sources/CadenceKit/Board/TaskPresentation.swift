import Foundation

/// Pure formatting for a board row. Lives here rather than in a view so it is
/// covered by tests - the app target is not linked into the test host.
public enum TaskPresentation {

    /// Compact relative age: now, 5m, 3h, 2d, 2w.
    ///
    /// A negative interval clamps to "now". The hook process and the app read
    /// the clock independently, and a row reading "-3h" would look broken.
    public static func age(from: Date, to now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(from))
        switch seconds {
        case ..<60: return "now"
        case ..<3_600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3_600))h"
        case ..<(14 * 86_400): return "\(Int(seconds / 86_400))d"
        default: return "\(Int(seconds / (7 * 86_400)))w"
        }
    }

    /// Short PR state label, or nil when there is no PR to talk about.
    public static func badge(for prState: PRState) -> String? {
        switch prState {
        case .none: return nil
        case .draft: return "draft"
        case .ready: return "ready"
        case .merged: return "merged"
        case .closed: return "closed"
        }
    }

    /// Secondary row line: repo, ticket when known, then age.
    public static func subtitle(for task: BoardTask, now: Date) -> String {
        var parts = [task.repoLabel]
        if let ticket = task.ticket { parts.append(ticket) }
        parts.append(age(from: task.lastSeenAt, to: now))
        return parts.joined(separator: " · ")
    }

    public static func isLive(_ task: BoardTask) -> Bool { task.archivedAt == nil }
}
