import Foundation
import Testing
@testable import CadenceKit

@Suite("SetupService.hookChaining")
struct HookChainingTests {

    let service = SetupService()
    let ours = "/Users/dev/.cadence/githooks"

    /// A directory standing in for whatever tool now owns core.hooksPath.
    func makeHooksDirectory(files: [String: String]) throws -> String {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-chain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, contents) in files {
            try contents.write(to: dir.appendingPathComponent(name),
                               atomically: true, encoding: .utf8)
        }
        return dir.path
    }

    @Test func aSidecarRecordingOurPathCountsAsChained() throws {
        // How the Tradify crew installer does it: it records the path it
        // displaced and hands off to it.
        let dir = try makeHooksDirectory(files: [
            "post-checkout": "#!/bin/sh\nexec \"$PREV_DIR/post-checkout\" \"$@\"\n",
            "previous-hookspath": ours,
        ])
        #expect(service.hooksPath(dir, chainsTo: ours))
    }

    @Test func aScriptNamingOurPathInlineCountsAsChained() throws {
        let dir = try makeHooksDirectory(files: [
            "post-checkout": "#!/bin/sh\nexec \(ours)/post-checkout \"$@\"\n",
        ])
        #expect(service.hooksPath(dir, chainsTo: ours))
    }

    @Test func anUnrelatedHooksDirectoryIsNotChained() throws {
        let dir = try makeHooksDirectory(files: [
            "post-checkout": "#!/bin/sh\necho something else\n",
            "pre-push": "#!/bin/sh\nexit 0\n",
        ])
        #expect(service.hooksPath(dir, chainsTo: ours) == false)
    }

    @Test func anEmptyHooksDirectoryIsNotChained() throws {
        #expect(service.hooksPath(try makeHooksDirectory(files: [:]), chainsTo: ours) == false)
    }

    @Test func aMissingHooksDirectoryIsNotChained() {
        #expect(service.hooksPath("/nonexistent/path/xyz", chainsTo: ours) == false)
    }

    @Test func binaryFilesDoNotDerailTheScan() throws {
        // A compiled helper alongside the scripts must not throw the scan off.
        let dir = try makeHooksDirectory(files: [
            "post-checkout": "#!/bin/sh\nexit 0\n",
            "previous-hookspath": ours,
        ])
        let binary = URL(fileURLWithPath: dir).appendingPathComponent("helper.bin")
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: binary)
        #expect(service.hooksPath(dir, chainsTo: ours))
    }
}
