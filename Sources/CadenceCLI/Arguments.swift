import Foundation

/// Minimal argv splitter. The package has no dependencies and the command
/// surface is small enough that swift-argument-parser is not worth pulling in.
///
/// Recognises `--flag`, `--key value`, `--key=value`, and bare positionals.
struct Arguments {
    private(set) var positionals: [String] = []
    private var flags: Set<String> = []
    private var values: [String: String] = [:]

    /// Flags that never take a value, so `--quiet list` does not swallow `list`.
    private static let valuelessFlags: Set<String> = ["quiet", "all", "json", "force", "off", "help"]

    init(_ raw: [String]) {
        var index = 0
        while index < raw.count {
            let argument = raw[index]
            if argument.hasPrefix("--") {
                let body = String(argument.dropFirst(2))
                if let equals = body.firstIndex(of: "=") {
                    values[String(body[body.startIndex..<equals])] = String(body[body.index(after: equals)...])
                } else if Self.valuelessFlags.contains(body) {
                    flags.insert(body)
                } else if index + 1 < raw.count, !raw[index + 1].hasPrefix("--") {
                    values[body] = raw[index + 1]
                    index += 1
                } else {
                    flags.insert(body)
                }
            } else {
                positionals.append(argument)
            }
            index += 1
        }
    }

    func flag(_ name: String) -> Bool { flags.contains(name) }
    func value(_ name: String) -> String? { values[name] }

    /// Positionals from `index` onward, space-joined. Used for free text such as
    /// a task name or a note, so quoting is optional at the shell.
    func rest(from index: Int) -> String? {
        guard positionals.count > index else { return nil }
        return positionals[index...].joined(separator: " ")
    }
}

/// stderr, so hook output never contaminates a caller parsing stdout.
func printError(_ message: String) {
    FileHandle.standardError.write(Data("cadence: \(message)\n".utf8))
}
