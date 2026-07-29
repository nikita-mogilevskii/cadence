import Foundation

let usage = """
cadence - Cadence board control

USAGE
  cadence task track [--quiet]              register the current branch
  cadence task name [--branch <b>] <name>   set a task's 2-3 word name
  cadence task list [--all] [--json]        show tasks
  cadence task rm [<id|branch>]             remove a task
  cadence task pin [<id|branch>] [--off]    keep a task visible once archived

  cadence note show                         print the scratchpad
  cadence note set <text>                   replace the scratchpad
  cadence note append <text>                add a scratchpad line

  cadence nudge set <text> [--provider <p>] set the assistant nudge
  cadence nudge refresh                     ask the assistant now
  cadence task autoname                     name tasks the agents missed
  cadence sync                              refresh state for this branch

  cadence setup [--fix]                     show setup state, or do it
  cadence install-hooks [--force]           install the global git hooks
  cadence uninstall-hooks                   remove them and restore config
  cadence install-agent-hooks               the Claude Code hook snippet

Without <id|branch>, commands act on the branch checked out here.
"""

let arguments = Arguments(Array(CommandLine.arguments.dropFirst()))

/// Dispatch lives in functions rather than nested switches: a top-level `switch`
/// assigning a `let` from inside a nested switch trips definite-initialisation.
func dispatchTask(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.count > 1 ? arguments.positionals[1] : nil {
    case "track": return TaskCommands.track(arguments)
    case "name": return TaskCommands.name(arguments)
    case "list": return TaskCommands.list(arguments)
    case "rm": return TaskCommands.remove(arguments)
    case "pin": return TaskCommands.pin(arguments)
    case "autoname": return AssistCommands.autoname(arguments)
    case let unknown?:
        printError("unknown task command '\(unknown)'")
        return 2
    case nil:
        printError("task needs a subcommand")
        return 2
    }
}

func dispatch(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.first {
    case "task": return dispatchTask(arguments)
    case "note": return NoteCommands.note(arguments)
    case "nudge":
        // `nudge refresh` generates; `nudge set` writes a literal.
        if arguments.positionals.count > 1, arguments.positionals[1] == "refresh" {
            return AssistCommands.refresh(arguments)
        }
        return NoteCommands.nudge(arguments)
    case "sync": return TaskCommands.sync(arguments)
    case "setup": return HookCommands.setup(arguments)
    case "install-hooks": return HookCommands.install(arguments)
    case "uninstall-hooks": return HookCommands.uninstall(arguments)
    case "install-agent-hooks": return HookCommands.installAgentHooks(arguments)
    case "agent-hook": return AgentHookCommand.claudePostBash(arguments)
    case "help", nil:
        print(usage)
        return 0
    case let unknown?:
        printError("unknown command '\(unknown)'")
        print(usage)
        return 2
    }
}

exit(dispatch(arguments))
