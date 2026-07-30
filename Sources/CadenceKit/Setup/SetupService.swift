import Foundation

/// Detects what is set up and fixes what is not.
///
/// Lives in CadenceKit because both surfaces need it: the app's setup panel
/// and `cadence install-hooks` must agree about what "installed" means, and two
/// copies of that judgement would drift.
public final class SetupService {

    public enum SetupError: Error, Equatable {
        case hooksPathTakenBy(String)
        case couldNotWrite(String)
        case nothingToLink
    }

    public static let hooksDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".cadence/githooks")
    static let backupKey = "cadence.previousHooksPath"

    /// The line appended to the global agent instructions. Both Claude Code and
    /// Devin read that file, so one line covers both tools.
    public static let agentRuleLine = "- After cutting a git branch (`checkout -b` / `switch -c` / `worktree add -b`), run `cadence task name <two or three words>` from inside the repo so the work is identifiable on the Cadence desktop widget. Be specific — \"Bulk Line Edit\", not \"Feature Work\". Skip main/master/develop."

    public static var agentInstructionsURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/CLAUDE.md")
    }

    public static var linkURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/bin/cadence")
    }

    private let git: GitProbing

    public init(git: GitProbing = GitCLI()) {
        self.git = git
    }

    // MARK: - Detection

    public func status(binaryPath: String?) -> SetupStatus {
        var done: Set<SetupStep> = []
        if isLinked(binaryPath: binaryPath) { done.insert(.cli) }
        if hooksInstalled() { done.insert(.gitHooks) }
        if agentRuleInstalled() { done.insert(.agentRule) }
        if pullRequestToolInstalled() { done.insert(.pullRequests) }
        if ToolLocator.resolve("claude") != nil || ToolLocator.resolve("devin") != nil {
            done.insert(.assistant)
        }
        return SetupStatus(completed: done)
    }

    /// Whether hooks and agents can reach a working `cadence`.
    ///
    /// Reachability, not identity: requiring the link to point at *this* binary
    /// would report "not linked" whenever a debug build asks, and would nag
    /// about a perfectly good install in /Applications.
    ///
    /// Being on disk is not enough. ~/.local/bin is NOT on the default macOS
    /// PATH - something has to put it there. Without that, `cadence task name`
    /// fails for every agent with "command not found" while the git hooks keep
    /// working from their absolute path, so the board fills up and nothing ever
    /// gets named. Reporting that as done would be a lie.
    public func isLinked(binaryPath: String? = nil) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: Self.linkURL.path)
                || ToolLocator.resolve("cadence") != nil else { return false }
        return isOnLoginShellPath()
    }

    /// Whether a login shell can find `cadence` - which is the environment
    /// agents actually run commands in.
    public func isOnLoginShellPath() -> Bool {
        ToolLocator.loginShellLookup("cadence") != nil
    }

    /// The shell profile to extend, based on the user's login shell.
    public static var shellProfileURL: URL {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        if shell.hasSuffix("bash") {
            let bashProfile = home.appendingPathComponent(".bash_profile")
            return FileManager.default.fileExists(atPath: bashProfile.path)
                ? bashProfile
                : home.appendingPathComponent(".bashrc")
        }
        return home.appendingPathComponent(".zshrc")
    }

    static let pathLineMarker = "# added by Cadence"

    /// Puts the link directory on PATH by appending one line to the profile.
    ///
    /// Appends, never rewrites, and only when the profile does not already put
    /// that directory on PATH. Matching on our own marker alone is not enough:
    /// most people who have this directory on PATH got it from some other
    /// installer, and keying off the marker appends a duplicate to a profile
    /// that was already correct.
    public func addLinkDirectoryToPath() throws {
        let url = Self.shellProfileURL
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        guard !profileAlreadyExportsLinkDirectory(existing) else { return }
        guard !isOnLoginShellPath() else { return }

        let directory = Self.linkURL.deletingLastPathComponent().path
            .replacingOccurrences(of: NSHomeDirectory(), with: "$HOME")
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let line = "\(separator)\n\(Self.pathLineMarker)\nexport PATH=\"\(directory):$PATH\"\n"
        do {
            try (existing + line).write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw SetupError.couldNotWrite(url.path)
        }
    }

    /// Whether an uncommented line in the profile already exports the link
    /// directory, however it was written.
    func profileAlreadyExportsLinkDirectory(_ profile: String) -> Bool {
        let literal = Self.linkURL.deletingLastPathComponent().path
        let tilde = literal.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let dollar = literal.replacingOccurrences(of: NSHomeDirectory(), with: "$HOME")
        return profile.split(separator: "\n").contains { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), line.contains("PATH") else { return false }
            return line.contains(literal) || line.contains(tilde) || line.contains(dollar)
        }
    }

    public func pullRequestToolInstalled() -> Bool {
        ToolLocator.resolve("gh") != nil
    }

    /// Whether our dispatchers actually run on checkout.
    ///
    /// Owning core.hooksPath is one way to be installed, not the only one.
    /// Other tools install global hooks the same way, and the well-behaved ones
    /// record the path they displaced and chain to it - so ours still fire.
    /// Reporting "not installed" there would send someone to install hooks they
    /// already have, and that install would either refuse (a foreign path) or,
    /// with --force, break the tool that was there first.
    public func hooksInstalled() -> Bool {
        guard scriptsPresent() else { return false }
        let current = currentHooksPath() ?? ""
        if current == Self.hooksDirectory.path { return true }
        guard !current.isEmpty else { return false }
        return hooksPath(current, chainsTo: Self.hooksDirectory.path)
    }

    private func scriptsPresent() -> Bool {
        HookScripts.names.allSatisfy {
            FileManager.default.isExecutableFile(
                atPath: Self.hooksDirectory.appendingPathComponent($0).path)
        }
    }

    /// Whether the directory now owning core.hooksPath hands off to ours.
    ///
    /// Any file in it naming our directory counts: the chaining tools either
    /// record the displaced path in a sidecar file or name it in the script.
    /// This is a heuristic, and deliberately a generous one - a false positive
    /// leaves a working setup alone, a false negative nags about a step that is
    /// already done.
    func hooksPath(_ directory: String, chainsTo ours: String) -> Bool {
        guard let entries = try? FileManager.default
            .contentsOfDirectory(atPath: directory) else { return false }
        return entries.contains { entry in
            let path = (directory as NSString).appendingPathComponent(entry)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
            return text.contains(ours)
        }
    }

    public func agentRuleInstalled() -> Bool {
        guard let text = try? String(contentsOf: Self.agentInstructionsURL, encoding: .utf8)
        else { return false }
        // Match on the command rather than the whole line, so reworded copies
        // still count. Nagging about a rule someone has already adapted is
        // worse than missing one.
        return text.contains("cadence task name")
    }

    private func currentHooksPath() -> String? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? git.run(["config", "--global", "--get", "core.hooksPath"], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Actions

    /// Symlinks the running binary onto PATH.
    public func link(binaryPath: String) throws {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw SetupError.nothingToLink
        }
        let link = Self.linkURL
        do {
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: link.path)
                || (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil {
                try FileManager.default.removeItem(at: link)
            }
            try FileManager.default.createSymbolicLink(atPath: link.path,
                                                       withDestinationPath: binaryPath)
        } catch {
            throw SetupError.couldNotWrite(link.path)
        }
        // Linking alone is not enough on a fresh machine, so finish the job.
        try addLinkDirectoryToPath()
    }

    /// Writes the dispatchers and points core.hooksPath at them.
    ///
    /// Refuses to replace someone else's hooks directory unless forced, and
    /// stashes the old value so uninstalling can put it back.
    public func installHooks(binaryPath: String, force: Bool = false) throws {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let existing = currentHooksPath() ?? ""
        if !existing.isEmpty, existing != Self.hooksDirectory.path, !force {
            throw SetupError.hooksPathTakenBy(existing)
        }
        do {
            try FileManager.default.createDirectory(at: Self.hooksDirectory,
                                                    withIntermediateDirectories: true)
            for name in HookScripts.names {
                guard let script = HookScripts.script(for: name, binary: binaryPath) else { continue }
                let url = Self.hooksDirectory.appendingPathComponent(name)
                try Data(script.utf8).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                      ofItemAtPath: url.path)
            }
            if !existing.isEmpty, existing != Self.hooksDirectory.path {
                _ = try git.run(["config", "--global", Self.backupKey, existing], in: home)
            }
            _ = try git.run(["config", "--global", "core.hooksPath",
                             Self.hooksDirectory.path], in: home)
        } catch let error as SetupError {
            throw error
        } catch {
            throw SetupError.couldNotWrite(Self.hooksDirectory.path)
        }
    }

    public func uninstallHooks() throws {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard currentHooksPath() == Self.hooksDirectory.path else { return }
        let previous = (try? git.run(["config", "--global", "--get", Self.backupKey], in: home))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if previous.isEmpty {
            _ = try? git.run(["config", "--global", "--unset", "core.hooksPath"], in: home)
        } else {
            _ = try? git.run(["config", "--global", "core.hooksPath", previous], in: home)
            _ = try? git.run(["config", "--global", "--unset", Self.backupKey], in: home)
        }
        try? FileManager.default.removeItem(at: Self.hooksDirectory)
    }

    /// Appends the naming instruction to the global agent instructions.
    ///
    /// Appends rather than rewrites, and only when the instruction is absent.
    /// That file is hand-maintained; adding a line to it is acceptable,
    /// reformatting it is not.
    public func installAgentRule() throws {
        guard !agentRuleInstalled() else { return }
        let url = Self.agentInstructionsURL
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let updated = existing + separator + Self.agentRuleLine + "\n"
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try updated.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw SetupError.couldNotWrite(url.path)
        }
    }

    /// The Claude Code hook snippet, for the clipboard.
    ///
    /// A hook fires at the exact moment a branch is created, where the rule
    /// relies on the model remembering mid-task. Worth having as well.
    public static func claudeHookSnippet(binaryPath: String) -> String {
        """
        {
          "matcher": "Bash",
          "hooks": [
            { "type": "command", "command": "\(binaryPath) agent-hook claude-post-bash" }
          ]
        }
        """
    }
}
