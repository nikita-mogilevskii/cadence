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

@Suite("BoardStore")
struct BoardStoreTests {

    func makeStore() throws -> (BoardStore, BoardFile) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cadence-store-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = BoardFile(directory: dir)
        // startWatching: false keeps these tests synchronous and deterministic.
        return (BoardStore(file: file, startWatching: false), file)
    }

    func task(branch: String = "TRA-1-alpha", archivedAt: Date? = nil) -> BoardTask {
        BoardTask(branch: branch, repoKey: "/repo/.git", repoLabel: "repo",
                  repoPath: "/repo", createdAt: Date(timeIntervalSince1970: 1),
                  lastSeenAt: Date(timeIntervalSince1970: 1), archivedAt: archivedAt)
    }

    @Test func visibleTasksExcludeArchived() throws {
        let (store, file) = try makeStore()
        try file.mutate { $0.tasks = [task(branch: "alpha"),
                                      task(branch: "beta", archivedAt: Date())] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["alpha"])
    }

    @Test func visibleTasksAreNewestFirst() throws {
        let (store, file) = try makeStore()
        var older = task(branch: "older")
        older.lastSeenAt = Date(timeIntervalSince1970: 100)
        var newer = task(branch: "newer")
        newer.lastSeenAt = Date(timeIntervalSince1970: 900)
        try file.mutate { $0.tasks = [older, newer] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["newer", "older"])
    }

    @Test func emptyBranchesSinkBelowBranchesWithCommits() throws {
        let (store, file) = try makeStore()
        var empty = task(branch: "flag-cleanup")
        empty.commitCount = 0
        empty.lastSeenAt = Date(timeIntervalSince1970: 9_000)   // touched most recently
        var working = task(branch: "TRA-14872-bulk-line-edit")
        working.commitCount = 12
        working.lastSeenAt = Date(timeIntervalSince1970: 100)   // cut this morning
        try file.mutate { $0.tasks = [empty, working] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["TRA-14872-bulk-line-edit", "flag-cleanup"])
    }

    @Test func pinnedArchivedTasksSinkBelowLiveOnes() throws {
        let (store, file) = try makeStore()
        var archived = task(branch: "shipped", archivedAt: Date(timeIntervalSince1970: 50))
        archived.pinned = true
        archived.lastSeenAt = Date(timeIntervalSince1970: 9_000)
        let live = task(branch: "in-progress")
        try file.mutate { $0.tasks = [archived, live] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["in-progress", "shipped"])
    }

    @Test func renamePersistsAndTrims() throws {
        let (store, file) = try makeStore()
        let existing = task()
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.rename(taskID: existing.id, to: "  Widget Dashboard  ")
        #expect(store.board.tasks[0].name == "Widget Dashboard")
        #expect(file.read().tasks[0].name == "Widget Dashboard")
    }

    @Test func renameToEmptyClearsTheName() throws {
        let (store, file) = try makeStore()
        var existing = task()
        existing.name = "Old Name"
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.rename(taskID: existing.id, to: "   ")
        #expect(store.board.tasks[0].name == nil)
    }

    @Test func dismissRemovesTheTask() throws {
        let (store, file) = try makeStore()
        let existing = task()
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        store.dismiss(taskID: existing.id)
        #expect(store.board.tasks.isEmpty)
        #expect(file.read().tasks.isEmpty)
    }

    @Test func pinKeepsArchivedTaskVisible() throws {
        let (store, file) = try makeStore()
        let existing = task(archivedAt: Date())
        try file.mutate { $0.tasks = [existing] }
        store.reload()
        #expect(store.visibleTasks.isEmpty)
        store.setPinned(taskID: existing.id, true)
        #expect(store.visibleTasks.count == 1)
    }

    @Test func scratchpadPersists() throws {
        let (store, _) = try makeStore()
        store.setScratchpad("ping Dan re QA env")
        #expect(store.scratchpad == "ping Dan re QA env")
    }

    @Test func outsideWriteIsPickedUpByReload() throws {
        // The CLI writing while the app is open is the normal case, not an edge.
        let (store, file) = try makeStore()
        #expect(store.visibleTasks.isEmpty)
        try file.mutate { $0.tasks = [task(branch: "written-by-the-cli")] }
        store.reload()
        #expect(store.visibleTasks.map(\.branch) == ["written-by-the-cli"])
    }
}
