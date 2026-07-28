import Foundation
import Testing
@testable import CadenceKit

@Suite("BoardFile")
struct BoardFileTests {

    /// Each test gets its own directory so they can run concurrently.
    func makeFile() throws -> BoardFile {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return BoardFile(directory: dir)
    }

    func sampleTask() -> BoardTask {
        BoardTask(branch: "TRA-1-alpha", repoKey: "/repo/.git", repoLabel: "repo",
                  repoPath: "/repo", createdAt: Date(timeIntervalSince1970: 1),
                  lastSeenAt: Date(timeIntervalSince1970: 1))
    }

    @Test func readingAbsentFileYieldsEmptyBoard() throws {
        let file = try makeFile()
        #expect(file.read() == Board.empty)
    }

    @Test func writeThenReadRoundTrips() throws {
        let file = try makeFile()
        var board = Board.empty
        board.tasks = [sampleTask()]
        board.scratchpad = "note"
        try file.write(board)
        #expect(file.read() == board)
    }

    @Test func corruptJSONYieldsEmptyBoardWithoutThrowing() throws {
        let file = try makeFile()
        try Data("{ not json".utf8).write(to: file.boardURL)
        #expect(file.read() == Board.empty)
    }

    @Test func mutateAppliesAndPersists() throws {
        let file = try makeFile()
        let result = try file.mutate { $0.scratchpad = "ping Dan" }
        #expect(result.scratchpad == "ping Dan")
        #expect(file.read().scratchpad == "ping Dan")
    }

    @Test func mutateSeesPreviousMutation() throws {
        let file = try makeFile()
        try file.mutate { $0.tasks = [sampleTask()] }
        let result = try file.mutate { $0.scratchpad = "second" }
        #expect(result.tasks.count == 1)
        #expect(result.scratchpad == "second")
    }

    @Test func writeIsAtomicAndLeavesNoStrayFiles() throws {
        let file = try makeFile()
        try file.write(Board.empty)
        let names = try FileManager.default
            .contentsOfDirectory(atPath: file.directory.path)
            .filter { $0 != "board.json" && $0 != "board.lock" }
        #expect(names.isEmpty)
    }

    @Test func concurrentMutationsAreAllApplied() async throws {
        // Five agent sessions and a human can all cut branches at once, so the
        // lock is what stops writers clobbering each other.
        let file = try makeFile()
        try file.write(Board.empty)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask {
                    try? file.mutate { board in
                        var task = self.sampleTask()
                        task.branch = "branch-\(index)"
                        board.tasks.append(task)
                    }
                }
            }
        }
        #expect(file.read().tasks.count == 20)
    }

    @Test func defaultDirectoryIsUnderApplicationSupport() {
        let path = BoardFile.defaultDirectory().path
        #expect(path.hasSuffix("/Application Support/Cadence"))
    }
}
