import Foundation
import CadenceKit

enum AssistCommands {

    /// `cadence nudge refresh` - generate now, ignoring the daily gate.
    static func refresh(_ arguments: Arguments) -> Int32 {
        let quiet = arguments.flag("quiet")
        guard NudgeService().refreshNow() else {
            if !quiet {
                printError("no assistant available, or nothing usable came back")
            }
            return 1
        }
        if !quiet, let nudge = BoardFile().read().nudge {
            print(nudge.text)
            print("(via \(nudge.provider))")
        }
        return 0
    }

    /// `cadence task autoname` - name anything the agents missed.
    static func autoname(_ arguments: Arguments) -> Int32 {
        let named = NudgeService().autoname()
        if !arguments.flag("quiet") {
            print(named == 0 ? "nothing to name" : "named \(named)")
        }
        return 0
    }
}
