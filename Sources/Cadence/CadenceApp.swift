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
