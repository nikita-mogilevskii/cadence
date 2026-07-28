import Foundation

/// Watches the board's containing directory and reports changes, debounced.
///
/// It watches the directory rather than board.json because an atomic write
/// renames a new file over the old one: the old inode our descriptor points at
/// is unlinked, so a file-level watch goes deaf after the very first write.
///
/// The callback arrives on this watcher's private queue, NOT the main queue.
/// Hopping to main is the consumer's job - BoardStore does it. Keeping the hop
/// out of here means the watcher carries no assumption about a running main
/// run loop, which is what makes it testable in a plain executable host.
public final class BoardWatcher {

    private let directory: URL
    private let debounce: TimeInterval
    private let onChange: () -> Void
    private let queue = DispatchQueue(label: "com.nikita.cadence.boardwatcher")

    private var source: DispatchSourceFileSystemObject?
    private var pendingWork: DispatchWorkItem?

    public init(directory: URL,
                debounce: TimeInterval = 0.15,
                onChange: @escaping () -> Void) {
        self.directory = directory
        self.debounce = debounce
        self.onChange = onChange
    }

    deinit { stop() }

    public func start() {
        guard source == nil else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: queue
        )
        source.setEventHandler { [weak self] in self?.scheduleCallback() }
        // The cancel handler owns closing the descriptor: cancellation is
        // asynchronous, so closing it anywhere else risks closing a descriptor
        // the source is still reading.
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }

    public func stop() {
        pendingWork?.cancel()
        pendingWork = nil
        source?.cancel()
        source = nil
    }

    private func scheduleCallback() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.onChange() }
        pendingWork = work
        queue.asyncAfter(deadline: .now() + debounce, execute: work)
    }
}
