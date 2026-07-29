import Foundation

/// Recognises shell commands that create a branch.
///
/// Used by the Claude Code hook to decide whether to ask the model to name the
/// work it just started. Matched loosely on purpose: the job is to catch the
/// shapes agents actually type, not to parse git. A false positive costs one
/// redundant instruction; a false negative loses the name.
public enum BranchCommandMatcher {

    private static let creators = ["checkout -b", "switch -c", "worktree add -b"]

    public static func createsBranch(_ command: String) -> Bool {
        let normalised = command
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard normalised.contains("git ") else { return false }
        return creators.contains { normalised.contains($0) }
    }
}
