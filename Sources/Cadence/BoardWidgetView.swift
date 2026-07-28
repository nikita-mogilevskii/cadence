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
