import AppKit
import SwiftUI
import CadenceKit

/// Borderless glass panel that lives on the desktop.
final class DesktopWidgetPanel: NSPanel {

    /// The scratchpad needs a text cursor, so the panel must be able to take
    /// key. It must never become main: it is not a document window and should
    /// not displace the frontmost app's window in the window server's eyes.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        hidesOnDeactivate = false        // it is a widget, not an inspector
        isMovableByWindowBackground = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .utilityWindow
        // Present on every Space, excluded from Mission Control cycling, and
        // still available beside a full-screen app.
        collectionBehavior = [.canJoinAllSpaces, .stationary,
                              .ignoresCycle, .fullScreenAuxiliary]
    }
}

extension WidgetLevel {
    /// `.desktop` sits one step above the desktop icons: over the wallpaper,
    /// under application windows. That is the glance placement.
    var windowLevel: NSWindow.Level {
        switch self {
        case .desktop:
            return NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .floating:
            return .floating
        }
    }
}

/// Owns the panel's lifetime and keeps its chrome in sync with WidgetSettings.
@MainActor
final class DesktopWidgetController: ObservableObject {

    static let contentWidth: CGFloat = 300
    /// Beyond this the content scrolls. A widget that grows without limit as
    /// branches pile up stops being a glance surface.
    static let maxContentHeight: CGFloat = 560

    @Published private(set) var isVisible = false

    /// Last height actually applied to the panel, used to break the resize
    /// feedback loop. See contentHeightChanged.
    private var appliedHeight: CGFloat = 0

    let settingsStore: WidgetSettingsStore

    private var panel: DesktopWidgetPanel?
    private var board: BoardStore?
    private var moveObserver: NSObjectProtocol?

    init(settingsStore: WidgetSettingsStore = WidgetSettingsStore()) {
        self.settingsStore = settingsStore
    }

    deinit {
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
    }

    /// Called once from the app. Idempotent, so a view that re-runs its task
    /// does not build a second panel.
    func attach(board: BoardStore) {
        guard self.board == nil else { return }
        self.board = board
        if settingsStore.settings.isVisible { show() }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        guard let board else { return }
        let panel = self.panel ?? makePanel(board: board)
        self.panel = panel
        panel.level = settingsStore.settings.level.windowLevel
        positionIfNeeded(panel)
        panel.orderFront(nil)
        isVisible = true
        settingsStore.settings.isVisible = true
    }

    func hide() {
        panel?.orderOut(nil)
        isVisible = false
        settingsStore.settings.isVisible = false
    }

    func setLevel(_ level: WidgetLevel) {
        settingsStore.settings.level = level
        panel?.level = level.windowLevel
    }

    /// Resizes the panel to fit its content, once per genuine change.
    ///
    /// The panel is NOT auto-sized by NSHostingController. `sizingOptions =
    /// [.preferredContentSize]` looks like the right answer and crashes the app:
    /// resizing the panel sets the hosting view's frame, AppKit fires a
    /// constraint update, SwiftUI recomputes geometry and reports a new
    /// preferred size, which resizes the panel again. With wrapping text -
    /// where height depends on width - that never converges, and the main
    /// thread dies of stack exhaustion.
    ///
    /// Two guards break it. The epsilon check drops the measurement that comes
    /// straight back from our own resize, and the async hop keeps the resize
    /// out of the layout pass that produced the measurement.
    func contentHeightChanged(_ height: CGFloat) {
        guard panel != nil, height > 0 else { return }
        let target = min(height, Self.maxContentHeight)
        guard abs(target - appliedHeight) > 0.5 else { return }
        appliedHeight = target
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel else { return }
            // Keep the top edge still: a widget pinned near the top of the
            // screen should grow downward, not crawl up the display.
            let top = panel.frame.maxY
            panel.setContentSize(NSSize(width: Self.contentWidth, height: target))
            panel.setFrameOrigin(NSPoint(x: panel.frame.origin.x, y: top - panel.frame.height))
        }
    }

    private func makePanel(board: BoardStore) -> DesktopWidgetPanel {
        let hosting = NSHostingController(
            rootView: BoardWidgetView()
                .environmentObject(board)
                .environmentObject(self)
        )
        // Deliberately no sizingOptions - see contentHeightChanged.

        let panel = DesktopWidgetPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.contentWidth, height: 200))
        panel.contentViewController = hosting

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rememberPosition() }
        }
        return panel
    }

    private func rememberPosition() {
        guard let panel else { return }
        settingsStore.settings.origin = panel.frame.origin
    }

    /// Restores the saved origin, clamped to the current display layout, or
    /// picks a top-right default the first time.
    private func positionIfNeeded(_ panel: DesktopWidgetPanel) {
        let frames = NSScreen.screens.map(\.visibleFrame)
        let size = panel.frame.size
        if let origin = WidgetSettings.clampedOrigin(settingsStore.settings.origin,
                                                     size: size,
                                                     visibleFrames: frames) {
            panel.setFrameOrigin(origin)
            return
        }
        guard let screen = NSScreen.main?.visibleFrame else { return }
        let inset: CGFloat = 24
        panel.setFrameOrigin(CGPoint(x: screen.maxX - size.width - inset,
                                     y: screen.maxY - size.height - inset))
    }
}
