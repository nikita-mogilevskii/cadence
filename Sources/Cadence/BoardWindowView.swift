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
