import Foundation

/// Pure decisions about what belongs on the board. No state, no side effects.
/// Public because CadenceCLI is a separate module and cannot use @testable.
public enum BoardEngine {

    /// Branches that never produce a task - long-lived integration branches
    /// and the detached-HEAD sentinel git reports.
    public static let ignoredBranches: Set<String> = ["main", "master", "develop", "HEAD"]

    public static func isTrackable(branch: String) -> Bool {
        let trimmed = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !ignoredBranches.contains(trimmed)
    }

    /// First Jira-style key in the branch, uppercased. nil when there is none.
    ///
    /// Hand-scanned rather than regex: bare-slash regex literals are off in
    /// Swift 5 language mode, and the typed-capture alternatives are noisier
    /// than the scan itself.
    public static func ticketKey(fromBranch branch: String) -> String? {
        let parts = branch.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        for (index, part) in parts.enumerated() {
            // A key is a letters-only chunk followed by a digits-only chunk,
            // which is how TRA-1234 survives splitting on the hyphen.
            guard part.allSatisfy(\.isLetter), index + 1 < parts.count else { continue }
            let next = parts[index + 1]
            guard next.allSatisfy(\.isNumber) else { continue }
            return "\(part.uppercased())-\(next)"
        }
        return nil
    }

    /// Human-ish name derived from the branch, used until an agent supplies one.
    /// Strips the leading path segments and the ticket key, then title-cases.
    ///
    /// Three words or fewer: all of them. More than three: the first two and the
    /// LAST. Branch specificity lives at the end, so plain truncation collapses
    /// exactly the branches that most need telling apart - two agents working one
    /// ticket produce names like `bulk-edit-table-cells` and
    /// `bulk-line-edit-virtualized`, whose first three words are near-identical.
    public static func provisionalName(fromBranch branch: String) -> String {
        let lastSegment = branch.split(separator: "/").last.map(String.init) ?? branch
        var remainder = lastSegment
        if let key = ticketKey(fromBranch: lastSegment) {
            remainder = lastSegment.replacingOccurrences(of: key, with: "",
                                                        options: [.caseInsensitive])
        }
        let all = remainder
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
        guard !all.isEmpty else { return branch }
        let words = all.count <= 3 ? all : [all[0], all[1], all[all.count - 1]]
        return words.joined(separator: " ")
    }
}

public extension BoardTask {
    /// Name shown until an agent supplies one. Lives here rather than in
    /// BoardModels so the model stays behaviour-free.
    var displayName: String {
        name ?? BoardEngine.provisionalName(fromBranch: branch)
    }
}
