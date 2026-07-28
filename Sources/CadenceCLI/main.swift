import Foundation

let usage = """
cadence - Cadence board control

USAGE
  cadence task track [--quiet]        register the current branch

Run `cadence help` for this message.
"""

let arguments = Arguments(Array(CommandLine.arguments.dropFirst()))

/// Dispatch lives in functions rather than nested switches: a top-level `switch`
/// assigning a `let` from inside a nested switch trips definite-initialisation.
func dispatchTask(_ arguments: Arguments) -> Int32 {
    switch arguments.positionals.count > 1 ? arguments.positionals[1] : nil {
    case "track": return TaskCommands.track(arguments)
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
