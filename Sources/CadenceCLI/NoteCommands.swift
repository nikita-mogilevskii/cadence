import Foundation
import CadenceKit

enum NoteCommands {

    /// `cadence note show | set <text> | append <text>`
    static func note(_ arguments: Arguments) -> Int32 {
        let file = BoardFile()
        let subcommand = arguments.positionals.count > 1 ? arguments.positionals[1] : "show"

        switch subcommand {
        case "show":
            print(file.read().scratchpad)
            return 0
        case "set", "append":
            guard let text = arguments.rest(from: 2) else {
                printError("usage: cadence note \(subcommand) <text>")
                return 2
            }
            do {
                try file.mutate { board in
                    if subcommand == "set" {
                        board.scratchpad = text
                    } else {
                        board.scratchpad = board.scratchpad.isEmpty
                            ? text
                            : board.scratchpad + "\n" + text
                    }
                }
            } catch {
                printError("could not update the board: \(error)")
                return 1
            }
            return 0
        default:
            printError("unknown note command '\(subcommand)'")
            return 2
        }
    }

    /// `cadence nudge set <text> [--provider claude]`
    /// Phase 4 generates nudges in-app; this command exists so an agent can push
    /// one directly, and so the board can be exercised before Phase 4 lands.
    static func nudge(_ arguments: Arguments) -> Int32 {
        guard arguments.positionals.count > 1, arguments.positionals[1] == "set" else {
            printError("usage: cadence nudge set <text> [--provider <name>]")
            return 2
        }
        guard let text = arguments.rest(from: 2) else {
            printError("usage: cadence nudge set <text> [--provider <name>]")
            return 2
        }
        let provider = arguments.value("provider") ?? "cli"
        do {
            try BoardFile().mutate { board in
                board.nudge = Nudge(text: text, generatedAt: Date(), provider: provider)
            }
        } catch {
            printError("could not update the board: \(error)")
            return 1
        }
        return 0
    }
}
