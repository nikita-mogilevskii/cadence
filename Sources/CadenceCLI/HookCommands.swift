import Foundation
import CadenceKit

enum HookCommands {

    static let hooksDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".cadence/githooks")
    /// Where the previous core.hooksPath is stashed so uninstall can restore it.
    private static let backupKey = "cadence.previousHooksPath"

    /// Absolute path to this binary.
    ///
    /// Not CommandLine.arguments[0]: when invoked through PATH that is just
    /// "cadence", and a hook resolving it against its own working directory
    /// would get a path that does not exist. Bundle.main reports where the
    /// running executable actually lives.
    private static var binaryPath: String {
        if let path = Bundle.main.executablePath, path.hasPrefix("/") { return path }
        let argument0 = CommandLine.arguments[0]
        if argument0.hasPrefix("/") { return argument0 }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(argument0).standardized.path
    }

    static func install(_ arguments: Arguments) -> Int32 {
        let git = GitCLI()
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let binary = binaryPath

        let existing = try? git.run(["config", "--global", "--get", "core.hooksPath"], in: home)
        let existingPath = existing?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if !existingPath.isEmpty, existingPath != hooksDirectory.path, !arguments.flag("force") {
            printError("""
                core.hooksPath is already set to \(existingPath).
                Re-run with --force to replace it; the current value will be saved \
                to git config \(backupKey) and restored by `cadence uninstall-hooks`.
                """)
            return 1
        }

        do {
            try FileManager.default.createDirectory(at: hooksDirectory,
                                                    withIntermediateDirectories: true)
            for name in HookScripts.names {
                guard let script = HookScripts.script(for: name, binary: binary) else { continue }
                let url = hooksDirectory.appendingPathComponent(name)
                try Data(script.utf8).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                      ofItemAtPath: url.path)
            }
            if !existingPath.isEmpty, existingPath != hooksDirectory.path {
                _ = try git.run(["config", "--global", backupKey, existingPath], in: home)
            }
            _ = try git.run(["config", "--global", "core.hooksPath", hooksDirectory.path], in: home)
        } catch {
            printError("could not install hooks: \(error)")
            return 1
        }

        print("""
            Installed hooks in \(hooksDirectory.path)
            core.hooksPath now points there. Repo-local hooks still run.
            Binary: \(binary)
            """)
        return 0
    }

    /// Prints what to add to make agents name their own tasks.
    ///
    /// Deliberately does not edit Claude Code's settings.json. That file is
    /// hand-maintained, often already full of hooks, and silently rewriting
    /// someone's agent configuration is not a thing a board widget should do.
    static func installAgentHooks(_ arguments: Arguments) -> Int32 {
        let binary = binaryPath
        let rulePath = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("agents/devin-rule.md").path

        print("""
            Claude Code
            -----------
            Add this to the PostToolUse array in ~/.claude/settings.json:

              {
                "matcher": "Bash",
                "hooks": [
                  { "type": "command", "command": "\(binary) agent-hook claude-post-bash" }
                ]
              }

            It fires after every Bash call, checks whether the command created a
            branch, and only then asks the model to name the task.

            Devin
            -----
            Devin has no hooks, only rules. Copy the rule into your Devin rules
            directory:

              devin rules            # shows where rules live
              cp \(rulePath) <that directory>/

            Backstop
            --------
            Anything still unnamed after ten minutes is named by the app, or by:

              cadence task autoname
            """)
        return 0
    }

    static func uninstall(_ arguments: Arguments) -> Int32 {
        let git = GitCLI()
        let home = URL(fileURLWithPath: NSHomeDirectory())

        let current = (try? git.run(["config", "--global", "--get", "core.hooksPath"], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard current == hooksDirectory.path else {
            printError("core.hooksPath is not managed by Cadence; nothing to do")
            return 0
        }

        let previous = (try? git.run(["config", "--global", "--get", backupKey], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if previous.isEmpty {
            _ = try? git.run(["config", "--global", "--unset", "core.hooksPath"], in: home)
        } else {
            _ = try? git.run(["config", "--global", "core.hooksPath", previous], in: home)
            _ = try? git.run(["config", "--global", "--unset", backupKey], in: home)
        }
        try? FileManager.default.removeItem(at: hooksDirectory)
        print("Removed Cadence hooks\(previous.isEmpty ? "" : "; restored core.hooksPath to \(previous)")")
        return 0
    }
}
