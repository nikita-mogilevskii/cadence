import Foundation
import CadenceKit

/// Thin wrappers over SetupService. The app's setup panel calls the same code,
/// so the two surfaces cannot disagree about what "installed" means.
enum HookCommands {

    /// Absolute path to this binary.
    ///
    /// Not CommandLine.arguments[0]: when invoked through PATH that is just
    /// "cadence", and a hook resolving it against its own working directory
    /// would get a path that does not exist.
    static var binaryPath: String {
        if let path = Bundle.main.executablePath, path.hasPrefix("/") { return path }
        let argument0 = CommandLine.arguments[0]
        if argument0.hasPrefix("/") { return argument0 }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(argument0).standardized.path
    }

    static func install(_ arguments: Arguments) -> Int32 {
        do {
            try SetupService().installHooks(binaryPath: binaryPath,
                                            force: arguments.flag("force"))
        } catch SetupService.SetupError.hooksPathTakenBy(let existing) {
            printError("""
                core.hooksPath is already set to \(existing).
                Re-run with --force to replace it; the current value is saved and \
                restored by `cadence uninstall-hooks`.
                """)
            return 1
        } catch {
            printError("could not install hooks: \(error)")
            return 1
        }
        print("""
            Installed hooks in \(SetupService.hooksDirectory.path)
            core.hooksPath now points there. Repo-local hooks still run.
            Binary: \(binaryPath)
            """)
        return 0
    }

    static func uninstall(_ arguments: Arguments) -> Int32 {
        let service = SetupService()
        guard service.hooksInstalled() else {
            printError("core.hooksPath is not managed by Cadence; nothing to do")
            return 0
        }
        do {
            try service.uninstallHooks()
        } catch {
            printError("could not remove hooks: \(error)")
            return 1
        }
        print("Removed Cadence hooks")
        return 0
    }

    /// `cadence setup` - the same checklist the app shows, for the terminal.
    static func setup(_ arguments: Arguments) -> Int32 {
        let service = SetupService()
        let status = service.status(binaryPath: binaryPath)

        if arguments.flag("fix") {
            return applyFixes(service: service, status: status)
        }

        print(status.summary)
        print("")
        for step in SetupStep.allCases {
            let mark = status.isDone(step) ? "[x]" : "[ ]"
            let optional = step.isRequired ? "" : "  (optional)"
            print("\(mark) \(step.title)\(optional)")
            print("    \(step.detail)")
        }
        print("")
        if status.isComplete {
            print("Nothing left to do.")
        } else {
            print("Run `cadence setup --fix` to do what can be done automatically,")
            print("or open the app and use Set up... in the menu bar panel.")
        }
        return 0
    }

    private static func applyFixes(service: SetupService, status: SetupStatus) -> Int32 {
        var failed = false
        for step in SetupStep.allCases where !status.isDone(step) {
            do {
                switch step {
                case .cli: try service.link(binaryPath: binaryPath)
                case .gitHooks: try service.installHooks(binaryPath: binaryPath)
                case .agentRule: try service.installAgentRule()
                case .pullRequests, .assistant:
                    // Nothing to install on someone's behalf.
                    print("- \(step.title): \(step.manualHint ?? "install it yourself")")
                    continue
                }
                print("- \(step.title): done")
            } catch {
                print("- \(step.title): \(error)")
                failed = true
            }
        }
        let after = service.status(binaryPath: binaryPath)
        print("")
        print(after.summary)
        return failed ? 1 : 0
    }

    /// Prints what cannot be automated: the Claude Code hook snippet.
    static func installAgentHooks(_ arguments: Arguments) -> Int32 {
        print("""
            The naming rule can be installed for you:

              cadence setup --fix

            It appends one line to ~/.claude/CLAUDE.md, which Devin reads as an
            always-on rule and Claude Code reads as global instructions.

            The Claude Code hook cannot be installed for you, because
            settings.json is yours. Add this to its PostToolUse array:

            \(SetupService.claudeHookSnippet(binaryPath: binaryPath))

            The hook fires the moment a branch is created, where the rule relies
            on the model remembering mid-task. Worth having as well as the rule,
            not instead of it.
            """)
        return 0
    }
}
