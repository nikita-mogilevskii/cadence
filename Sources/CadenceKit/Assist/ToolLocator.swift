import Foundation

/// Finds command line tools by absolute path.
///
/// An LSUIElement app launched from Finder inherits none of the login shell's
/// PATH, so claude, devin and gh are all invisible to a naive Process launch.
/// Known install locations are checked first because asking a login shell costs
/// a subprocess and a full shell startup.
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
