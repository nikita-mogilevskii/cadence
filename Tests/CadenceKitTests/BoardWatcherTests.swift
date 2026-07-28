import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardWatcher")
struct BoardWatcherTests {

    func makeDirectory() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func firesAfterAnAtomicWrite() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let fired = Fired()
        let watcher = BoardWatcher(directory: dir, debounce: 0.05) { fired.signal() }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(100))
        try file.mutate { $0.scratchpad = "changed" }

        #expect(await fired.wait(timeout: 2.0))
    }

    @Test func coalescesABurstOfWritesIntoOneCallback() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let counter = Counter()
        let watcher = BoardWatcher(directory: dir, debounce: 0.3) { counter.increment() }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(100))
        for index in 0..<5 {
            try file.mutate { $0.scratchpad = "write \(index)" }
        }
        try await Task.sleep(for: .milliseconds(900))

        #expect(counter.value == 1)
    }

    @Test func stopSilencesTheCallback() async throws {
        let dir = try makeDirectory()
        let file = BoardFile(directory: dir)
        try file.write(.empty)

        let counter = Counter()
        let watcher = BoardWatcher(directory: dir, debounce: 0.05) { counter.increment() }
        watcher.start()
        try await Task.sleep(for: .milliseconds(100))
        watcher.stop()

        try file.mutate { $0.scratchpad = "after stop" }
        try await Task.sleep(for: .milliseconds(400))

        #expect(counter.value == 0)
    }
}

/// Minimal thread-safe helpers so the tests do not depend on a concurrency library.
final class Fired: @unchecked Sendable {
    private let lock = NSLock()
    private var didFire = false

    func signal() {
        lock.lock(); didFire = true; lock.unlock()
    }

    /// Locking lives in a synchronous method: NSLock is unavailable from an
    /// async context, and is an error under the Swift 6 language mode.
    private func read() -> Bool {
        lock.lock(); defer { lock.unlock() }; return didFire
    }

    func wait(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if read() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
