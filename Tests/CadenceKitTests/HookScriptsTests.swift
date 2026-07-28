import Foundation
import Testing
@testable import CadenceKit

@Suite("HookScripts")
struct HookScriptsTests {

    let binary = "/Users/dev/.local/bin/cadence"

    func script(_ name: String) -> String {
        HookScripts.script(for: name, binary: binary)!
    }

    @Test func bothHookNamesProduceAScript() {
        for name in HookScripts.names {
            #expect(HookScripts.script(for: name, binary: binary) != nil)
        }
        #expect(HookScripts.script(for: "pre-commit", binary: binary) == nil)
    }

    @Test func scriptsAreShellWithAnAbsoluteBinaryPath() {
        for name in HookScripts.names {
            let text = script(name)
            #expect(text.hasPrefix("#!/bin/sh"))
            #expect(text.contains("CADENCE_BIN=\"\(binary)\""))
        }
    }

    /// The regression this whole type exists for.
    ///
    /// `git rev-parse --git-path hooks/<name>` honours core.hooksPath, so under
    /// a global hooks directory it resolves to the dispatcher itself and the
    /// chaining exec recurses without bound - a fork bomb on every checkout in
    /// every repository on the machine.
    @Test func chainingNeverResolvesTheHookThroughGitPath() {
        for name in HookScripts.names {
            #expect(script(name).contains("--git-path") == false)
            #expect(script(name).contains("--git-common-dir"))
        }
    }

    @Test func chainingRefusesToExecItself() {
        for name in HookScripts.names {
            #expect(script(name).contains("\"$repo_hook\" != \"$0\""))
        }
    }

    @Test func chainingTargetsTheMatchingRepoHook() {
        #expect(script("post-checkout").contains("hooks/post-checkout"))
        #expect(script("pre-push").contains("hooks/pre-push"))
        // A hook must never chain into a different hook's script.
        #expect(script("post-checkout").contains("hooks/pre-push") == false)
        #expect(script("pre-push").contains("hooks/post-checkout") == false)
    }

    @Test func postCheckoutOnlyActsOnBranchCheckouts() {
        // $3 is 1 for a branch checkout and 0 for a file checkout. Acting on
        // file checkouts would fire on every `git checkout -- <path>`.
        #expect(script("post-checkout").contains("[ \"$3\" = \"1\" ]"))
    }

    @Test func everyInvocationOfTheBinaryIsFailureTolerant() {
        // A hook must never fail a checkout or a push. Match only lines that
        // actually invoke the binary, not the `[ -x "$CADENCE_BIN" ]` guards.
        for name in HookScripts.names {
            let text = script(name)
            let invocations = text
                .split(separator: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("\"$CADENCE_BIN\"") }
            #expect(invocations.count == 1)
            for line in invocations {
                #expect(line.contains("|| true"))
            }
            #expect(text.hasSuffix("exit 0"))
        }
    }

    @Test func prePushCallsSyncAndPostCheckoutCallsTrack() {
        #expect(script("post-checkout").contains("task track --quiet"))
        #expect(script("pre-push").contains("sync --quiet"))
    }
}
