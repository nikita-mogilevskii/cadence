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
        // Fences first, so their contents do not survive as stray backticks.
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
    ///
    /// Clamping matters more than it looks: a model that explains itself rather
    /// than answering would otherwise put a paragraph on a 300pt row.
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

    /// Splits on sentence-ending punctuation, but only when it is actually
    /// ending a sentence.
    ///
    /// A full stop counts only if what follows is whitespace or the end of the
    /// text. Without that check `BoardWidgetView.swift` splits into two
    /// "sentences" and comes back out as `BoardWidgetView. swift` - filenames,
    /// version numbers and abbreviations all break the naive rule, and a model
    /// talking about code produces them constantly.
    private static func firstSentences(of text: String, limit: Int) -> String {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            guard character == "." || character == "!" || character == "?" else { continue }
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            guard next.isWhitespace else { continue }
            sentences.append(current.trimmingCharacters(in: .whitespaces))
            current = ""
            if sentences.count == limit { break }
        }
        if sentences.isEmpty {
            return current.trimmingCharacters(in: .whitespaces)
        }
        return sentences.joined(separator: " ")
    }

    /// Trims on a word boundary and marks the cut.
    ///
    /// Without the ellipsis an over-long single sentence just stops, which
    /// reads as a bug rather than as trimming.
    private static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let cut = text.prefix(limit - 1)
        let body = cut.lastIndex(of: " ").map { String(cut[cut.startIndex..<$0]) }
            ?? String(cut)
        return body.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "\u{2026}"
    }
}
