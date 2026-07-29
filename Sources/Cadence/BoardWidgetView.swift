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
            VStack(alignment: .leading, spacing: BoardTheme.sectionGap) {
                tasks
                assistant
                notes
            }
            .padding(BoardTheme.panelPadding)
            // The glass backs the whole panel. GlassEffectContainer coordinates
            // blending between glass elements but paints nothing itself, and the
            // window's own background is clear.
            .glassEffect(.regular,
                         in: .rect(cornerRadius: BoardTheme.panelCorner))
        }
        .frame(width: DesktopWidgetController.contentWidth)
        .onAppear { board.reload() }
        .onReceive(clock) { now = $0 }
    }

    // MARK: Sections

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Eyebrow(text: "In flight")
                Spacer()
                Text("\(board.visibleTasks.count)")
                    .font(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                Button {
                    openWindow(id: BoardWindowView.windowID)
                    NSApp.activate()
                } label: {
                    Image(systemName: "macwindow")
                }
                .buttonStyle(.plain)
                .imageScale(.small)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .help("Open the board window")
            }
            .padding(.horizontal, BoardTheme.rowPaddingH)

            if board.visibleTasks.isEmpty {
                emptyState
            } else {
                VStack(alignment: .leading, spacing: BoardTheme.rowGap) {
                    ForEach(board.visibleTasks) { task in
                        TaskRowView(task: task, now: now)
                    }
                }
                .animation(.smooth(duration: 0.22), value: board.visibleTasks.map(\.id))
            }
        }
    }

    /// An empty screen is an invitation to act, so it says what fills it.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Nothing in flight")
                .font(BoardTheme.bodyText)
                .foregroundStyle(.secondary)
            Text("Branches you check out show up here.")
                .font(BoardTheme.taskDetail)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
        .padding(.vertical, 4)
    }

    private var assistant: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: "Assistant")
            NudgeView()
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: "Notes")
            ScratchpadView()
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
    }
}
