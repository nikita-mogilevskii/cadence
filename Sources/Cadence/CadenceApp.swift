import SwiftUI
import CadenceKit

@main
struct CadenceApp: App {
    @StateObject private var store = CycleStore()
    @StateObject private var board = BoardStore()
    @StateObject private var widget = DesktopWidgetController()
    private let watcher = PRWatcher()
    private let nudges = NudgeService()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(store)
                .environmentObject(board)
                .environmentObject(widget)
                // Both calls are idempotent, so re-opening the menu bar panel
                // does not build a second panel or a second poll timer. The
                // watcher writes through BoardFile, so BoardStore picks results
                // up through the file watcher with no extra wiring.
                .task {
                    widget.attach(board: board)
                    watcher.start()
                    nudges.start()
                }
        } label: {
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.window)

        Window("Cadence Board", id: BoardWindowView.windowID) {
            BoardWindowView()
                .environmentObject(board)
        }
        .defaultSize(width: 520, height: 560)

        Window("Set Up Cadence", id: SetupView.windowID) {
            SetupView()
        }
        .windowResizability(.contentSize)
    }
}
