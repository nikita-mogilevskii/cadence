import Foundation
import Combine

/// Single source of truth for the board in the app process. Mirrors CycleStore:
/// owns its state, persists every mutation, and republishes when an outside
/// process changes the file underneath it.
public final class BoardStore: ObservableObject {

    @Published public private(set) var board: Board

    private let file: BoardFile
    private var watcher: BoardWatcher?

    public init(file: BoardFile = BoardFile(), startWatching: Bool = true) {
        self.file = file
        self.board = file.read()
        guard startWatching else { return }
        // BoardWatcher fires on its own queue, so the hop to main happens here:
        // @Published drives SwiftUI and must be touched on the main thread.
        watcher = BoardWatcher(directory: file.directory) { [weak self] in
            DispatchQueue.main.async { self?.reload() }
        }
        watcher?.start()
    }

    deinit { watcher?.stop() }

    // MARK: - Derived state

    /// Board rows in priority order: live work above pinned-but-archived,
    /// branches with commits above branches with none, then most recently
    /// touched. Sorting on lastSeenAt alone sinks a Shippable Unit branch cut at
    /// 08:00 and worked all day below a branch touched once in the afternoon.
    public var visibleTasks: [BoardTask] {
        board.tasks
            .filter(BoardEngine.isVisible)
            .sorted { left, right in
                let leftLive = left.archivedAt == nil
                let rightLive = right.archivedAt == nil
                if leftLive != rightLive { return leftLive }
                // nil means not measured yet, which must not rank as empty.
                let leftHasWork = (left.commitCount ?? 1) > 0
                let rightHasWork = (right.commitCount ?? 1) > 0
                if leftHasWork != rightHasWork { return leftHasWork }
                return left.lastSeenAt > right.lastSeenAt
            }
    }

    public var scratchpad: String { board.scratchpad }
    public var nudge: Nudge? { board.nudge }

    // MARK: - Mutations

    /// Re-reads from disk. Called by the watcher and on view appear.
    public func reload() {
        board = file.read()
    }

    /// An empty name clears it, so the task falls back to its provisional name
    /// rather than showing a blank row.
    public func rename(taskID: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        apply { board in
            guard let index = board.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            board.tasks[index].name = trimmed.isEmpty ? nil : trimmed
        }
    }

    public func dismiss(taskID: UUID) {
        apply { board in board.tasks.removeAll { $0.id == taskID } }
    }

    public func setPinned(taskID: UUID, _ pinned: Bool) {
        apply { board in
            guard let index = board.tasks.firstIndex(where: { $0.id == taskID }) else { return }
            board.tasks[index].pinned = pinned
        }
    }

    public func setScratchpad(_ text: String) {
        apply { board in board.scratchpad = text }
    }

    /// Every mutation goes through the file lock, because the CLI may be writing
    /// at the same moment. A failed write leaves in-memory state untouched.
    private func apply(_ body: (inout Board) -> Void) {
        guard let updated = try? file.mutate(body) else { return }
        board = updated
    }
}
