# Cadence Board — Phase 2 Implementation Plan

> **Status: shipped, then substantially reworked.** The checkboxes below are the
> plan as written. Two things in it were wrong. `GlassEffectContainer` paints
> nothing itself, so putting `glassEffect` on the header alone left the panel
> unreadable over a dark wallpaper — the glass now backs the whole panel. And
> `NSHostingController.sizingOptions = [.preferredContentSize]` crashed the app
> every time the widget's height changed: resizing the panel re-triggered the
> layout that produced the size, and with wrapping text it never converged. The
> panel is now sized explicitly from a measurement taken inside a `ScrollView`,
> behind an epsilon and an async hop. The visual design was also reworked
> afterwards around the state rail; see `BoardTheme` and `TaskAccent`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Put the Phase 1 board on screen — a desktop widget styled like the rest of Cadence, plus a resizable management window, both driven by the existing `BoardStore`.

**Architecture:** Two new surfaces over one store. A borderless `NSPanel` subclass hosts a SwiftUI board at desktop window level across all Spaces; a standard SwiftUI `Window` scene provides full editing. All display logic that can be pure is pushed into `CadenceKit` (`WidgetSettings`, `TaskPresentation`) so it is tested; the views themselves are thin and verified by manual smoke.

**Tech Stack:** SwiftUI, AppKit (`NSPanel`, `NSHostingController`), macOS 26 Liquid Glass (`glassEffect`, `GlassEffectContainer`), swift-testing via the `CadenceTests` executable host.

**Spec:** [`2026-07-29-cadence-board-design.md`](../specs/2026-07-29-cadence-board-design.md) — sections "UI" and "Architecture".
**Builds on:** [`2026-07-29-cadence-board-phase1.md`](2026-07-29-cadence-board-phase1.md) — `BoardStore`, `BoardEngine`, `BoardTask` already exist and are unchanged by this phase.

## Global Constraints

- Platform floor **macOS 26**, Swift tools **6.2**, every target in **language mode v5**.
- **Zero third-party dependencies.**
- Tests run with **`swift run CadenceTests`**, never `swift test`.
- Test style is swift-testing: `@Suite("Name") struct XTests { @Test func camelCaseName() { #expect(...) } }`.
- **Anything testable goes in `CadenceKit`.** The `Cadence` app target is not linked into the test host, so logic left in a view is logic nobody checks. Views hold layout only.
- Row interaction must mirror `Sources/Cadence/WeekRowView.swift` — `@State private var isHovering`, hover reveals a `pencil` `Image(systemName:)` with `.buttonStyle(.plain)` and `.foregroundStyle(.secondary)`. The feature must read as part of Cadence, not bolted on.
- The app is `LSUIElement = true` (no Dock icon). Every window-showing path must account for that.
- Existing menu bar behaviour and `cycleConfig.v1` are untouched. `PanelView` gains rows; nothing in it moves.
- Widget UI state lives in **`UserDefaults`**, not `board.json`. It is per-machine window chrome, not shared state, and the CLI must never write it.
- No emoji in source, comments, commit messages, or UI text.
- Commit after every task.

---

## File Structure

**Created:**

| Path | Responsibility |
|---|---|
| `Sources/CadenceKit/Board/WidgetSettings.swift` | Codable widget chrome: visibility, level, origin; screen clamping; `UserDefaults` persistence |
| `Sources/CadenceKit/Board/TaskPresentation.swift` | Pure formatters: relative age, PR badge, row subtitle |
| `Sources/Cadence/DesktopWidgetPanel.swift` | `NSPanel` subclass + `DesktopWidgetController` |
| `Sources/Cadence/BoardWidgetView.swift` | The widget's SwiftUI content |
| `Sources/Cadence/TaskRowView.swift` | One task row, hover to rename or dismiss |
| `Sources/Cadence/NudgeView.swift` | Assistant nudge row |
| `Sources/Cadence/ScratchpadView.swift` | Autosaving free-form notes |
| `Sources/Cadence/BoardWindowView.swift` | Management window content |
| `Tests/CadenceKitTests/WidgetSettingsTests.swift` | Round trip, clamping, persistence |
| `Tests/CadenceKitTests/TaskPresentationTests.swift` | Every formatter branch |

**Modified:**

| Path | Change |
|---|---|
| `Sources/Cadence/CadenceApp.swift` | Add `BoardStore`, the widget controller, and the `Window` scene |
| `Sources/Cadence/PanelView.swift` | Two rows in `FooterView`: widget toggle, open board |

---

### Task 1: Widget settings and screen clamping

**Files:**
- Create: `Sources/CadenceKit/Board/WidgetSettings.swift`
- Create: `Tests/CadenceKitTests/WidgetSettingsTests.swift`

**Interfaces:**
- Consumes: nothing beyond Foundation and CoreGraphics.
- Produces: `WidgetLevel` (enum `.desktop`/`.floating`), `WidgetSettings` (struct: `isVisible: Bool`, `level: WidgetLevel`, `origin: CGPoint?`), `WidgetSettings.clampedOrigin(_:size:visibleFrames:) -> CGPoint?`, `WidgetSettingsStore` (class: `@Published settings`, `load`, `save`). Task 3 owns a `WidgetSettingsStore`.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/WidgetSettingsTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("WidgetSettings")
struct WidgetSettingsTests {

    let size = CGSize(width: 300, height: 400)
    /// One 1920x1080 screen with its origin at zero.
    let oneScreen = [CGRect(x: 0, y: 0, width: 1920, height: 1080)]

    @Test func defaultsAreHiddenAtDesktopLevel() {
        let settings = WidgetSettings()
        #expect(settings.isVisible == false)
        #expect(settings.level == .desktop)
        #expect(settings.origin == nil)
    }

    @Test func roundTripsThroughCodable() throws {
        var settings = WidgetSettings()
        settings.isVisible = true
        settings.level = .floating
        settings.origin = CGPoint(x: 120, y: 340)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(WidgetSettings.self, from: data) == settings)
    }

    // MARK: clampedOrigin

    @Test func originFullyOnScreenIsUnchanged() {
        let origin = CGPoint(x: 100, y: 100)
        #expect(WidgetSettings.clampedOrigin(origin, size: size,
                                             visibleFrames: oneScreen) == origin)
    }

    @Test func nilOriginStaysNil() {
        // nil means "never positioned"; the controller picks a default.
        #expect(WidgetSettings.clampedOrigin(nil, size: size, visibleFrames: oneScreen) == nil)
    }

    @Test func originOffTheRightEdgeIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: 1900, y: 100),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 1620, y: 100))   // 1920 - 300
    }

    @Test func originOffTheTopIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: 100, y: 1000),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 100, y: 680))    // 1080 - 400
    }

    @Test func negativeOriginIsPulledBack() {
        let clamped = WidgetSettings.clampedOrigin(CGPoint(x: -500, y: -500),
                                                   size: size, visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 0, y: 0))
    }

    @Test func originOnASecondScreenIsKept() {
        // Unplugging a monitor must not teleport the widget, but leaving it on a
        // screen that is still attached must not move it either.
        let twoScreens = [CGRect(x: 0, y: 0, width: 1920, height: 1080),
                          CGRect(x: 1920, y: 0, width: 1920, height: 1080)]
        let origin = CGPoint(x: 2000, y: 200)
        #expect(WidgetSettings.clampedOrigin(origin, size: size,
                                             visibleFrames: twoScreens) == origin)
    }

    @Test func originOnADisconnectedScreenFallsBackToTheFirst() {
        let origin = CGPoint(x: 2000, y: 200)
        let clamped = WidgetSettings.clampedOrigin(origin, size: size,
                                                   visibleFrames: oneScreen)
        #expect(clamped == CGPoint(x: 1620, y: 200))
    }

    @Test func noScreensLeavesTheOriginAlone() {
        // Nothing sensible to clamp to; do not invent a position.
        let origin = CGPoint(x: 2000, y: 200)
        #expect(WidgetSettings.clampedOrigin(origin, size: size, visibleFrames: []) == origin)
    }

    // MARK: persistence

    func makeStore() -> (WidgetSettingsStore, UserDefaults) {
        let suite = "cadence-widget-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (WidgetSettingsStore(defaults: defaults), defaults)
    }

    @Test func freshStoreUsesDefaults() {
        let (store, _) = makeStore()
        #expect(store.settings == WidgetSettings())
    }

    @Test func settingsPersistAcrossInstances() {
        let (store, defaults) = makeStore()
        store.settings.isVisible = true
        store.settings.level = .floating
        store.settings.origin = CGPoint(x: 42, y: 43)
        #expect(WidgetSettingsStore(defaults: defaults).settings == store.settings)
    }

    @Test func corruptStoredDataFallsBackToDefaults() {
        let (_, defaults) = makeStore()
        defaults.set(Data("not json".utf8), forKey: WidgetSettingsStore.storageKey)
        #expect(WidgetSettingsStore(defaults: defaults).settings == WidgetSettings())
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'WidgetSettings' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/WidgetSettings.swift`:

```swift
import Foundation
import CoreGraphics
import Combine

/// Where the desktop widget sits in the window stack.
public enum WidgetLevel: String, Codable, Sendable, CaseIterable {
    /// Above the wallpaper, below application windows. The glance placement.
    case desktop
    /// Above everything. A HUD, for when the widget is being actively watched.
    case floating

    public var label: String {
        switch self {
        case .desktop: return "Behind windows"
        case .floating: return "Always on top"
        }
    }
}

/// Per-machine window chrome for the desktop widget.
///
/// Deliberately NOT in board.json: this is local UI state, and the CLI has no
/// business reading or writing it.
public struct WidgetSettings: Codable, Equatable, Sendable {
    public var isVisible: Bool
    public var level: WidgetLevel
    public var origin: CGPoint?     // nil = never positioned

    public init(isVisible: Bool = false,
                level: WidgetLevel = .desktop,
                origin: CGPoint? = nil) {
        self.isVisible = isVisible
        self.level = level
        self.origin = origin
    }

    /// Keeps a saved origin usable after the display layout changes.
    ///
    /// An origin still fully inside some attached screen is returned untouched,
    /// so a multi-monitor setup does not shuffle the widget on every launch.
    /// Otherwise it is clamped into the first screen. With no screens at all
    /// the origin is returned as-is rather than invented.
    public static func clampedOrigin(_ origin: CGPoint?,
                                     size: CGSize,
                                     visibleFrames: [CGRect]) -> CGPoint? {
        guard let origin else { return nil }
        guard let first = visibleFrames.first else { return origin }
        let fits = visibleFrames.contains { frame in
            frame.contains(CGRect(origin: origin, size: size))
        }
        if fits { return origin }
        let maxX = max(first.minX, first.maxX - size.width)
        let maxY = max(first.minY, first.maxY - size.height)
        return CGPoint(x: min(max(origin.x, first.minX), maxX),
                       y: min(max(origin.y, first.minY), maxY))
    }
}

/// Persists `WidgetSettings` in UserDefaults, mirroring CycleStore's approach.
public final class WidgetSettingsStore: ObservableObject {

    public static let storageKey = "widgetSettings.v1"

    @Published public var settings: WidgetSettings {
        didSet { persist() }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(WidgetSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = WidgetSettings()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 13 tests in the `WidgetSettings` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/WidgetSettings.swift Tests/CadenceKitTests/WidgetSettingsTests.swift
git commit -m "feat: widget chrome settings with screen clamping"
```

---

### Task 2: Row presentation formatters

**Files:**
- Create: `Sources/CadenceKit/Board/TaskPresentation.swift`
- Create: `Tests/CadenceKitTests/TaskPresentationTests.swift`

**Interfaces:**
- Consumes: `BoardTask`, `PRState`.
- Produces: `TaskPresentation.age(from:to:) -> String`, `TaskPresentation.badge(for:) -> String?`, `TaskPresentation.subtitle(for:now:) -> String`, `TaskPresentation.isLive(_:) -> Bool`. Tasks 4 and 6 render these.

- [ ] **Step 1: Write the failing test**

Create `Tests/CadenceKitTests/TaskPresentationTests.swift`:

```swift
import Foundation
import Testing
@testable import CadenceKit

@Suite("TaskPresentation")
struct TaskPresentationTests {

    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func after(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func task(prState: PRState = .none,
              repoLabel: String = "cadence",
              ticket: String? = nil,
              archivedAt: Date? = nil) -> BoardTask {
        BoardTask(branch: "TRA-1-alpha", repoKey: "/repo/.git", repoLabel: repoLabel,
                  repoPath: "/repo", ticket: ticket, createdAt: t0, lastSeenAt: t0,
                  prState: prState, archivedAt: archivedAt)
    }

    // MARK: age

    @Test func ageUnderAMinuteReadsAsNow() {
        #expect(TaskPresentation.age(from: t0, to: after(30)) == "now")
    }

    @Test func ageInMinutes() {
        #expect(TaskPresentation.age(from: t0, to: after(60)) == "1m")
        #expect(TaskPresentation.age(from: t0, to: after(59 * 60)) == "59m")
    }

    @Test func ageInHours() {
        #expect(TaskPresentation.age(from: t0, to: after(3600)) == "1h")
        #expect(TaskPresentation.age(from: t0, to: after(23 * 3600)) == "23h")
    }

    @Test func ageInDays() {
        #expect(TaskPresentation.age(from: t0, to: after(86_400)) == "1d")
        #expect(TaskPresentation.age(from: t0, to: after(13 * 86_400)) == "13d")
    }

    @Test func ageInWeeks() {
        #expect(TaskPresentation.age(from: t0, to: after(14 * 86_400)) == "2w")
    }

    @Test func futureTimestampsClampToNow() {
        // Clock skew between the hook process and the app must not render "-3h".
        #expect(TaskPresentation.age(from: after(3600), to: t0) == "now")
    }

    // MARK: badge

    @Test func onlyDraftAndArchivedStatesCarryABadge() {
        #expect(TaskPresentation.badge(for: .none) == nil)
        #expect(TaskPresentation.badge(for: .draft(number: 1)) == "draft")
        #expect(TaskPresentation.badge(for: .ready(number: 1)) == "ready")
        #expect(TaskPresentation.badge(for: .merged(number: 1)) == "merged")
        #expect(TaskPresentation.badge(for: .closed(number: 1)) == "closed")
    }

    // MARK: subtitle

    @Test func subtitleIsRepoThenTicketThenAge() {
        let subtitle = TaskPresentation.subtitle(for: task(ticket: "TRA-1234"), now: after(7200))
        #expect(subtitle == "cadence · TRA-1234 · 2h")
    }

    @Test func subtitleOmitsAnAbsentTicket() {
        #expect(TaskPresentation.subtitle(for: task(), now: after(7200)) == "cadence · 2h")
    }

    // MARK: isLive

    @Test func liveMeansNotArchived() {
        #expect(TaskPresentation.isLive(task()))
        #expect(TaskPresentation.isLive(task(archivedAt: t0)) == false)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift run CadenceTests`
Expected: compile failure — `cannot find 'TaskPresentation' in scope`.

- [ ] **Step 3: Write the implementation**

Create `Sources/CadenceKit/Board/TaskPresentation.swift`:

```swift
import Foundation

/// Pure formatting for a board row. Lives here rather than in a view so it is
/// covered by tests - the app target is not linked into the test host.
public enum TaskPresentation {

    /// Compact relative age: now, 5m, 3h, 2d, 2w.
    ///
    /// A negative interval clamps to "now". The hook process and the app read
    /// the clock independently, and a row reading "-3h" would look broken.
    public static func age(from: Date, to now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(from))
        switch seconds {
        case ..<60: return "now"
        case ..<3_600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3_600))h"
        case ..<(14 * 86_400): return "\(Int(seconds / 86_400))d"
        default: return "\(Int(seconds / (7 * 86_400)))w"
        }
    }

    /// Short PR state label, or nil when there is no PR to talk about.
    public static func badge(for prState: PRState) -> String? {
        switch prState {
        case .none: return nil
        case .draft: return "draft"
        case .ready: return "ready"
        case .merged: return "merged"
        case .closed: return "closed"
        }
    }

    /// Secondary row line: repo, ticket when known, then age.
    public static func subtitle(for task: BoardTask, now: Date) -> String {
        var parts = [task.repoLabel]
        if let ticket = task.ticket { parts.append(ticket) }
        parts.append(age(from: task.lastSeenAt, to: now))
        return parts.joined(separator: " · ")
    }

    public static func isLive(_ task: BoardTask) -> Bool { task.archivedAt == nil }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift run CadenceTests`
Expected: PASS, 10 tests in the `TaskPresentation` suite.

- [ ] **Step 5: Commit**

```bash
git add Sources/CadenceKit/Board/TaskPresentation.swift Tests/CadenceKitTests/TaskPresentationTests.swift
git commit -m "feat: board row presentation formatters"
```

---

### Task 3: The desktop panel

**Files:**
- Create: `Sources/Cadence/DesktopWidgetPanel.swift`

**Interfaces:**
- Consumes: `WidgetSettings`, `WidgetSettingsStore`, `BoardStore`.
- Produces: `DesktopWidgetPanel: NSPanel`, `DesktopWidgetController: ObservableObject` with `attach(board:)`, `toggle()`, `show()`, `hide()`, `setLevel(_:)`, `var isVisible: Bool`. Task 7 wires the controller into the app.

No unit tests: this is AppKit window configuration with no branchable logic of its own — the clamping it depends on was tested in Task 1. Verified by the smoke test in Task 8.

- [ ] **Step 1: Write the panel and controller**

Create `Sources/Cadence/DesktopWidgetPanel.swift`:

```swift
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

    @Published private(set) var isVisible = false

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

    private func makePanel(board: BoardStore) -> DesktopWidgetPanel {
        let hosting = NSHostingController(
            rootView: BoardWidgetView()
                .environmentObject(board)
                .environmentObject(self)
        )
        // Let SwiftUI drive the panel's height as rows come and go.
        hosting.sizingOptions = [.preferredContentSize]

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
```

- [ ] **Step 2: Verify it compiles**

Run: `swift build`
Expected: failure — `cannot find 'BoardWidgetView' in scope`. That view arrives in Task 4; this step confirms nothing else is wrong.

- [ ] **Step 3: Commit**

```bash
git add Sources/Cadence/DesktopWidgetPanel.swift
git commit -m "feat: desktop-level glass panel and its controller"
```

---

### Task 4: Task row and widget content

**Files:**
- Create: `Sources/Cadence/TaskRowView.swift`
- Create: `Sources/Cadence/BoardWidgetView.swift`

**Interfaces:**
- Consumes: `BoardStore`, `BoardTask`, `TaskPresentation`, `DesktopWidgetController`.
- Produces: `TaskRowView`, `BoardWidgetView`. Task 6 reuses `TaskRowView` in the management window.

- [ ] **Step 1: Write the row**

Create `Sources/Cadence/TaskRowView.swift`. The hover, pencil, and inline-edit
idiom is lifted from `WeekRowView` on purpose:

```swift
import SwiftUI
import CadenceKit

struct TaskRowView: View {
    @EnvironmentObject private var board: BoardStore
    let task: BoardTask
    let now: Date

    @State private var isEditing = false
    @State private var isHovering = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(TaskPresentation.isLive(task) ? AnyShapeStyle(.tint)
                                                    : AnyShapeStyle(.secondary))
                .frame(width: 6, height: 6)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 1) {
                if isEditing {
                    TextField("Task name", text: $draft)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .onSubmit { save() }
                        .onExitCommand { isEditing = false }
                        .onAppear { focused = true }
                } else {
                    Text(task.displayName)
                        .lineLimit(1)
                }

                Text(TaskPresentation.subtitle(for: task, now: now))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if let badge = TaskPresentation.badge(for: task.prState) {
                Text(badge)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background {
                        Capsule().fill(.secondary.opacity(0.15))
                    }
            }

            if isHovering, !isEditing {
                Button {
                    draft = task.name ?? task.displayName
                    isEditing = true
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Rename task")

                Button {
                    board.dismiss(taskID: task.id)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Remove from the board")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { hovering in isHovering = hovering }
    }

    private func save() {
        board.rename(taskID: task.id, to: draft)
        isEditing = false
    }
}
```

- [ ] **Step 2: Write the widget content**

Create `Sources/Cadence/BoardWidgetView.swift`. `Combine` is imported
explicitly for `Timer.publish` rather than leaning on SwiftUI re-exporting it:

```swift
import SwiftUI
import Combine
import CadenceKit

struct BoardWidgetView: View {
    @EnvironmentObject private var board: BoardStore
    @EnvironmentObject private var widget: DesktopWidgetController
    @Environment(\.openWindow) private var openWindow

    /// Ages are relative, so the rows need a clock. One timer for the whole
    /// widget, a minute apart - the shortest unit any row displays.
    @State private var now = Date()
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                header

                if board.visibleTasks.isEmpty {
                    Text("No branches in flight.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(board.visibleTasks) { task in
                            TaskRowView(task: task, now: now)
                        }
                    }
                }

                Divider()
                NudgeView()

                Divider()
                ScratchpadView()
            }
            .padding(12)
        }
        .frame(width: DesktopWidgetController.contentWidth)
        .onAppear { board.reload() }
        .onReceive(clock) { now = $0 }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("In flight")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text("\(board.visibleTasks.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                openWindow(id: BoardWindowView.windowID)
                NSApp.activate()
            } label: {
                Image(systemName: "square.on.square")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Open the board window")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}
```

- [ ] **Step 3: Verify it compiles**

Run: `swift build`
Expected: failure — `cannot find 'NudgeView' in scope`. Those arrive in Task 5.

- [ ] **Step 4: Commit**

```bash
git add Sources/Cadence/TaskRowView.swift Sources/Cadence/BoardWidgetView.swift
git commit -m "feat: task row and desktop widget content"
```

---

### Task 5: Nudge and scratchpad

**Files:**
- Create: `Sources/Cadence/NudgeView.swift`
- Create: `Sources/Cadence/ScratchpadView.swift`

**Interfaces:**
- Consumes: `BoardStore`, `Nudge`, `TaskPresentation`.
- Produces: `NudgeView`, `ScratchpadView`. Both reused by Task 6.

- [ ] **Step 1: Write the nudge row**

Create `Sources/Cadence/NudgeView.swift`:

```swift
import SwiftUI
import CadenceKit

/// Shows the assistant's two sentences. Phase 4 generates them; until then this
/// renders whatever `cadence nudge set` last wrote, and an invitation otherwise.
struct NudgeView: View {
    @EnvironmentObject private var board: BoardStore

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label("Assistant", systemImage: "sparkles")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let nudge = board.nudge {
                Text(nudge.text)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Text("via \(nudge.provider) · \(TaskPresentation.age(from: nudge.generatedAt, to: Date()))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text("Nothing yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}
```

- [ ] **Step 2: Write the scratchpad**

Create `Sources/Cadence/ScratchpadView.swift`:

```swift
import SwiftUI
import CadenceKit

/// Free-form notes. Debounced so a burst of keystrokes is one board write and
/// one file-watch wake-up, not one per character.
struct ScratchpadView: View {
    @EnvironmentObject private var board: BoardStore

    @State private var text = ""
    @State private var saveTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Notes", systemImage: "text.alignleft")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            TextEditor(text: $text)
                .font(.caption)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 44, maxHeight: 120)
                .focused($focused)
                .onChange(of: text) { _, newValue in scheduleSave(newValue) }
        }
        .padding(.horizontal, 8)
        .onAppear { text = board.scratchpad }
        .onChange(of: board.scratchpad) { _, incoming in
            // An outside write (the CLI, or the other surface) wins only while
            // the user is not typing here, so it cannot eat an edit mid-word.
            if !focused, incoming != text { text = incoming }
        }
    }

    private func scheduleSave(_ value: String) {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            board.setScratchpad(value)
        }
    }
}
```

- [ ] **Step 3: Verify it compiles**

Run: `swift build`
Expected: failure — `cannot find 'BoardWindowView' in scope`, referenced from
`BoardWidgetView`'s header button. That arrives in Task 6.

- [ ] **Step 4: Commit**

```bash
git add Sources/Cadence/NudgeView.swift Sources/Cadence/ScratchpadView.swift
git commit -m "feat: assistant nudge and autosaving scratchpad"
```

---

### Task 6: Management window

**Files:**
- Create: `Sources/Cadence/BoardWindowView.swift`

**Interfaces:**
- Consumes: `BoardStore`, `TaskRowView`, `ScratchpadView`, `BoardEngine`.
- Produces: `BoardWindowView` with `static let windowID = "board"`. Task 7 registers the `Window` scene.

- [ ] **Step 1: Write the window content**

Create `Sources/Cadence/BoardWindowView.swift`:

```swift
import SwiftUI
import Combine
import CadenceKit

/// The full board: everything the widget shows, plus archived work and the
/// controls that are too fiddly for a 300pt panel.
struct BoardWindowView: View {
    static let windowID = "board"

    @EnvironmentObject private var board: BoardStore

    @State private var showArchived = false
    @State private var repoFilter: String?
    @State private var now = Date()
    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private var repos: [String] {
        Array(Set(board.board.tasks.map(\.repoLabel))).sorted()
    }

    private var tasks: [BoardTask] {
        let base = showArchived
            ? board.board.tasks.sorted { $0.lastSeenAt > $1.lastSeenAt }
            : board.visibleTasks
        guard let repoFilter else { return base }
        return base.filter { $0.repoLabel == repoFilter }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            toolbar
            Divider()

            if tasks.isEmpty {
                Spacer()
                Text(showArchived ? "Nothing here yet." : "No branches in flight.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(tasks) { task in
                            HStack(spacing: 4) {
                                TaskRowView(task: task, now: now)
                                pinButton(for: task)
                            }
                            .opacity(TaskPresentation.isLive(task) ? 1 : 0.55)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            Divider()
            ScratchpadView()
                .padding(.vertical, 8)
        }
        .frame(minWidth: 420, minHeight: 320)
        .onAppear { board.reload() }
        .onReceive(clock) { now = $0 }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $showArchived) {
                Text("Active").tag(false)
                Text("All").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 140)

            Picker("Repo", selection: $repoFilter) {
                Text("All repos").tag(String?.none)
                ForEach(repos, id: \.self) { repo in
                    Text(repo).tag(String?.some(repo))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 200)

            Spacer()

            Text("\(tasks.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// Pinning is the only way an archived task stays on the widget, so it
    /// belongs here rather than in the cramped panel.
    private func pinButton(for task: BoardTask) -> some View {
        Button {
            board.setPinned(taskID: task.id, !task.pinned)
        } label: {
            Image(systemName: task.pinned ? "pin.fill" : "pin")
        }
        .buttonStyle(.plain)
        .foregroundStyle(task.pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        .help(task.pinned ? "Unpin" : "Keep on the widget once archived")
        .padding(.trailing, 10)
    }
}
```

- [ ] **Step 2: Verify it compiles**

Run: `swift build`
Expected: PASS for every file written so far — the app target still does not
reference the widget controller, which Task 7 fixes, but nothing is missing.

- [ ] **Step 3: Commit**

```bash
git add Sources/Cadence/BoardWindowView.swift
git commit -m "feat: board management window"
```

---

### Task 7: Wire both surfaces into the app

**Files:**
- Modify: `Sources/Cadence/CadenceApp.swift`
- Modify: `Sources/Cadence/PanelView.swift`

**Interfaces:**
- Consumes: everything above.
- Produces: a running app with both surfaces reachable.

- [ ] **Step 1: Rewrite the app entry point**

Replace `Sources/Cadence/CadenceApp.swift` with:

```swift
import SwiftUI
import CadenceKit

@main
struct CadenceApp: App {
    @StateObject private var store = CycleStore()
    @StateObject private var board = BoardStore()
    @StateObject private var widget = DesktopWidgetController()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(store)
                .environmentObject(board)
                .environmentObject(widget)
                // attach() is idempotent, so re-opening the menu bar panel does
                // not build a second desktop panel.
                .task { widget.attach(board: board) }
        } label: {
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.window)

        Window("Cadence Board", id: BoardWindowView.windowID) {
            BoardWindowView()
                .environmentObject(board)
        }
        .defaultSize(width: 520, height: 560)
    }
}
```

- [ ] **Step 2: Add the two menu bar rows**

In `Sources/Cadence/PanelView.swift`, replace `FooterView` with:

```swift
struct FooterView: View {
    @EnvironmentObject private var widget: DesktopWidgetController
    @Environment(\.openWindow) private var openWindow
    @State private var launchAtLogin = LoginItem.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Show desktop widget", isOn: Binding(
                get: { widget.isVisible },
                set: { _ in widget.toggle() }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)

            if widget.isVisible {
                Picker("", selection: Binding(
                    get: { widget.settingsStore.settings.level },
                    set: { widget.setLevel($0) }
                )) {
                    ForEach(WidgetLevel.allCases, id: \.self) { level in
                        Text(level.label).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }

            Button("Open board...") {
                openWindow(id: BoardWindowView.windowID)
                // LSUIElement apps do not come forward on their own.
                NSApp.activate()
            }
            .buttonStyle(.plain)
            .font(.caption)

            HStack {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .onChange(of: launchAtLogin) { _, wanted in
                        LoginItem.set(wanted)
                        launchAtLogin = LoginItem.isEnabled  // reverts if registration failed
                    }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }
}
```

- [ ] **Step 3: Build and run the suite**

Run: `swift build && swift run CadenceTests`
Expected: build succeeds, 134 tests in 13 suites pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/Cadence/CadenceApp.swift Sources/Cadence/PanelView.swift
git commit -m "feat: widget toggle, level picker and board window in the menu bar"
```

---

### Task 8: Smoke test the running app

**Files:**
- Modify: `README.md`

This phase's real verification. Every step is manual, because none of it can be
asserted from a test host.

- [ ] **Step 1: Build the bundle**

```bash
./build.sh
open build/Cadence.app
```

- [ ] **Step 2: Seed the board so there is something to look at**

```bash
cadence task track                      # from this repo
cadence task name Widget Dashboard
cadence note set "ping Dan re QA env"
cadence nudge set "Two sentences of assistant opinion here." --provider cli
```

- [ ] **Step 3: Walk the checklist**

Each of these must hold. A failure here is a real defect, not a nit.

- [ ] Menu bar still shows the cycle week. Nothing about Phase 1's behaviour changed.
- [ ] `Show desktop widget` reveals a glass panel with the seeded task, the note and the nudge.
- [ ] The panel has no title bar, no traffic lights, and does not appear in Mission Control's window cycle.
- [ ] At `Behind windows`, another app's window covers the widget. At `Always on top`, it does not. Switching is immediate.
- [ ] Dragging anywhere on the panel body moves it. Quit and relaunch: it returns to the same place.
- [ ] Switching Spaces keeps the widget present.
- [ ] Clicking the widget does not raise or activate any other Cadence window.
- [ ] Hovering a row reveals the pencil and the x. Renaming commits on Enter and cancels on Escape, exactly as a week row does.
- [ ] Typing in the scratchpad works with the widget at desktop level, and the text survives a relaunch.
- [ ] `cadence task track` in another repo makes a second row appear **without touching the app** — inside a second or so.
- [ ] `cadence task rm <branch>` makes the row disappear, same latency.
- [ ] `Open board...` brings the window to the front. It is resizable, filters by repo, toggles Active/All, and pins.
- [ ] A pinned, archived task stays on the widget; an unpinned archived one does not.
- [ ] The widget's height tracks the number of rows rather than clipping or leaving a gap.
- [ ] Unchecking the toggle hides the widget, and it stays hidden across a relaunch.

- [ ] **Step 4: Update the README**

In the `## Board (in development)` section, replace the last paragraph with:

```markdown
The desktop widget and the board window are live. Turn the widget on from the
menu bar panel, and choose whether it sits behind your windows or on top of
them. PR state and the assistant nudge are not wired up yet, so nothing
auto-archives — clear finished work with `cadence task rm`, or from the board
window.
```

- [ ] **Step 5: Commit**

```bash
git add README.md
git commit -m "docs: desktop widget and board window are live"
```

---

## Phase 2 exit criteria

- [ ] `swift run CadenceTests` passes, with new suites `WidgetSettings` and `TaskPresentation`.
- [ ] `./build.sh` produces a bundle whose app shows both surfaces.
- [ ] Every box in Task 3's checklist is ticked.
- [ ] An outside `cadence` CLI write reaches the widget within about a second, with no user action.
- [ ] The menu bar cycle feature behaves exactly as it did before this phase.

## Known gaps after Phase 2

- Nothing auto-archives: `prState` stays `.none` for every task until Phase 3.
- The nudge only shows what `cadence nudge set` wrote; generation is Phase 4.
- Ages come from a one-minute timer, so a row can read up to a minute stale. Deliberate — a per-second timer to render "3m" instead of "2m" is not worth the wake-ups.

## Not in this phase

- **Phase 3** — `PRWatcher` and `GitHubCLI`: per-task `gh pr list --head`, the per-repo `for-each-ref` and commit counts that feed `BoardEngine.reconcile`, and `repoPath` re-derivation for removed worktrees.
- **Phase 4** — `AssistantProvider`, `claude -p` to `devin -p` fallback, nudge generation, and the Claude Code hook plus Devin rule that name tasks.
