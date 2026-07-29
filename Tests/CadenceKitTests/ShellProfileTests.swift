import Foundation
import Testing
@testable import CadenceKit

@Suite("SetupService.shellProfile")
struct ShellProfileTests {

    let service = SetupService()
    var home: String { NSHomeDirectory() }

    // MARK: already-exports detection

    @Test func aLiteralPathExportIsDetected() {
        #expect(service.profileAlreadyExportsLinkDirectory(
            "export PATH=\"\(home)/.local/bin:$PATH\""))
    }

    @Test func aDollarHomeExportIsDetected() {
        #expect(service.profileAlreadyExportsLinkDirectory(
            "export PATH=\"$HOME/.local/bin:$PATH\""))
    }

    @Test func aTildeExportIsDetected() {
        #expect(service.profileAlreadyExportsLinkDirectory(
            "export PATH=~/.local/bin:$PATH"))
    }

    @Test func aCommentedOutTemplateIsNotDetected() {
        // The stock oh-my-zsh profile ships this commented out. Treating it as
        // configured would leave the directory off PATH with no step left to
        // fix it.
        #expect(service.profileAlreadyExportsLinkDirectory(
            "# export PATH=$HOME/bin:$HOME/.local/bin:/usr/local/bin:$PATH") == false)
    }

    @Test func anUnrelatedProfileIsNotDetected() {
        #expect(service.profileAlreadyExportsLinkDirectory(
            "export PATH=\"/opt/homebrew/bin:$PATH\"\nalias ll='ls -la'") == false)
    }

    @Test func anEmptyProfileIsNotDetected() {
        #expect(service.profileAlreadyExportsLinkDirectory("") == false)
    }

    @Test func aMentionOutsideAPathAssignmentIsNotDetected() {
        // A comment or an unrelated variable naming the directory must not
        // count as having put it on PATH.
        #expect(service.profileAlreadyExportsLinkDirectory(
            "MY_TOOLS=\"$HOME/.local/bin\"") == false)
    }

    // MARK: profile selection

    @Test func theProfileMatchesTheLoginShell() {
        // zsh is the macOS default; the path is chosen from $SHELL.
        let path = SetupService.shellProfileURL.path
        #expect(path.hasSuffix(".zshrc") || path.hasSuffix(".bash_profile")
                || path.hasSuffix(".bashrc"))
        #expect(path.hasPrefix(NSHomeDirectory()))
    }
}
