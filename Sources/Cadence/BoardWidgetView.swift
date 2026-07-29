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
    @State private var isThinking = false
    @State private var setupStatus = SetupStatus.none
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
        .onAppear {
            board.reload()
            refreshSetupStatus()
        }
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
    ///
    /// Two different empty states, because they call for different things.
    /// Never set up means nothing will ever arrive, and the answer is a button.
    /// Set up but quiet means the board is working and you have shipped
    /// everything, which needs no help at all.
    @ViewBuilder
    private var emptyState: some View {
        if setupStatus.isUsable {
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
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Not connected yet")
                    .font(BoardTheme.bodyText)
                    .foregroundStyle(.secondary)
                Text("Cadence needs a couple of minutes of setup before branches start appearing here.")
                    .font(BoardTheme.taskDetail)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Set up Cadence") {
                    openWindow(id: SetupView.windowID)
                    NSApp.activate()
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, BoardTheme.rowPaddingH)
            .padding(.vertical, 4)
        }
    }

    private var assistant: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Eyebrow(text: "Assistant")
                Spacer()
                if isThinking {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                } else {
                    Button { askAssistant() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .imageScale(.small)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .help("Ask the assistant now")
                }
            }
            NudgeView()
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
        .animation(.easeOut(duration: 0.15), value: isThinking)
    }

    /// Reads git config, so off the main thread. Only consulted when the board
    /// is empty, which is the only time the answer changes anything.
    private func refreshSetupStatus() {
        guard board.visibleTasks.isEmpty else { return }
        let cli = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/cadence").path
        Task.detached(priority: .utility) {
            let found = SetupService().status(binaryPath: cli)
            await MainActor.run { setupStatus = found }
        }
    }

    /// Subprocess and network work, so off the main thread. The board is
    /// written through BoardFile, so the reload arrives via the file watcher.
    private func askAssistant() {
        isThinking = true
        Task.detached(priority: .utility) {
            // Built inside the task rather than held as a property: the view is
            // main-actor isolated, and this runs off it.
            _ = NudgeService().refreshNow()
            await MainActor.run { isThinking = false }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow(text: "Notes")
            ScratchpadView()
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
    }
}
