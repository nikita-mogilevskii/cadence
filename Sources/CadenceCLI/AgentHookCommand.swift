import Foundation
import CadenceKit

/// The responder Claude Code invokes as a PostToolUse hook.
///
/// Claude Code has hooks; Devin has only rules and skills. That asymmetry is
/// why naming has three layers rather than one - this covers Claude Code, a
/// rules blob covers Devin, and NudgeService backstops whatever both miss.
enum AgentHookCommand {

    /// Reads the PostToolUse payload on stdin. When the command just created a
    /// branch, emits the JSON that tells Claude Code to instruct the model.
    ///
    /// Always exits 0. A hook that fails is a hook that interrupts the agent,
    /// and naming a board task is never worth that.
    static func claudePostBash(_ arguments: Arguments) -> Int32 {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let payload = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              let toolInput = payload["tool_input"] as? [String: Any],
              let command = toolInput["command"] as? String,
              BranchCommandMatcher.createsBranch(command) else {
            return 0
        }

        let instruction = """
            You just created a git branch. Give it a short name on the Cadence \
            board so it is identifiable on the developer's desktop widget:

              cadence task name <two or three words>

            Run it from inside the repository. Be specific - "Bulk Line Edit", \
            not "Feature Work". Do not run it for main, master or develop.
            """

        let output: [String: Any] = [
            "hookSpecificOutput": [
                "hookEventName": "PostToolUse",
                "additionalContext": instruction,
            ],
        ]
        if let data = try? JSONSerialization.data(withJSONObject: output) {
            FileHandle.standardOutput.write(data)
        }
        return 0
    }
}
