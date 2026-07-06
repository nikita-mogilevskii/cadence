import SwiftUI
import CadenceKit

@main
struct CadenceApp: App {
    @StateObject private var store = CycleStore()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(store)
        } label: {
            Text(store.menuBarTitle)
        }
        .menuBarExtraStyle(.window)
    }
}
