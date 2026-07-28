import Foundation

/// Owns board.json. Every write is lock-guarded and atomic, because the app,
/// the CLI, and concurrent git hooks are separate processes writing one file.
public struct BoardFile: Sendable {

    public enum BoardFileError: Error {
        case lockTimedOut
    }

    public let directory: URL

    public var boardURL: URL { directory.appendingPathComponent("board.json") }
    public var lockURL: URL { directory.appendingPathComponent("board.lock") }

    /// A checkout must never stall on a stuck lock.
    private static let lockTimeout: TimeInterval = 2.0
    private static let lockRetryInterval: TimeInterval = 0.01

    public init(directory: URL = BoardFile.defaultDirectory()) {
        self.directory = directory
    }

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Cadence")
    }

    /// Never throws: a missing or corrupt file is indistinguishable from an
    /// empty board as far as the UI is concerned, and losing the widget is a
    /// worse outcome than losing a stale task list.
    public func read() -> Board {
        guard let data = try? Data(contentsOf: boardURL),
              let board = try? Self.decoder.decode(Board.self, from: data) else {
            return .empty
        }
        return board
    }

    public func write(_ board: Board) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(board)
        // .atomic writes a temp file in the same directory and renames it, so a
        // concurrent reader sees either the old file or the new one, never a
        // half-written one.
        try data.write(to: boardURL, options: .atomic)
    }

    /// Lock-guarded read-modify-write. This is the only safe way to change the
    /// board from a process that is not the app.
    @discardableResult
    public func mutate(_ body: (inout Board) -> Void) throws -> Board {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = try acquireLock()
        defer {
            flock(descriptor, LOCK_UN)
            close(descriptor)
        }
        var board = read()
        body(&board)
        board.version = Board.currentVersion
        try write(board)
        return board
    }

    private func acquireLock() throws -> Int32 {
        let descriptor = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw BoardFileError.lockTimedOut }
        let deadline = Date().addingTimeInterval(Self.lockTimeout)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            guard Date() < deadline else {
                close(descriptor)
                throw BoardFileError.lockTimedOut
            }
            Thread.sleep(forTimeInterval: Self.lockRetryInterval)
        }
        return descriptor
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
