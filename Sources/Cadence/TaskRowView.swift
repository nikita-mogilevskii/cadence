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

    private var accent: TaskAccent { TaskAccent.accent(for: task) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // The signature: reading down this edge tells you the state of
            // every branch without reading a word.
            Capsule()
                .fill(BoardTheme.railColor(accent))
                .opacity(BoardTheme.railOpacity(accent))
                .frame(width: BoardTheme.railWidth)

            VStack(alignment: .leading, spacing: 1) {
                if isEditing {
                    TextField("Task name", text: $draft)
                        .textFieldStyle(.plain)
                        .font(BoardTheme.taskName)
                        .focused($focused)
                        .onSubmit { save() }
                        .onExitCommand { isEditing = false }
                        .onAppear { focused = true }
                } else {
                    Text(task.displayName)
                        .font(BoardTheme.taskName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text(TaskPresentation.subtitle(for: task, now: now))
                    .font(BoardTheme.taskDetail)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            // Actions replace the badge on hover: the row is narrow, and both
            // at once crowds it.
            if isHovering, !isEditing {
                rowActions
            } else if let badge = TaskPresentation.badge(for: task.prState) {
                Text(badge.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(BoardTheme.railColor(accent))
                    .opacity(0.9)
            }
        }
        .padding(.horizontal, BoardTheme.rowPaddingH)
        .padding(.vertical, BoardTheme.rowPaddingV)
        .background {
            RoundedRectangle(cornerRadius: BoardTheme.rowCorner, style: .continuous)
                .fill(.primary.opacity(isHovering ? 0.06 : 0))
        }
        .contentShape(.rect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hovering }
        }
    }

    private var rowActions: some View {
        HStack(spacing: 8) {
            Button {
                draft = task.name ?? task.displayName
                isEditing = true
            } label: {
                Image(systemName: "pencil")
            }
            .help("Rename task")

            Button {
                withAnimation(.smooth(duration: 0.2)) { board.dismiss(taskID: task.id) }
            } label: {
                Image(systemName: "xmark")
            }
            .help("Remove from the board")
        }
        .buttonStyle(.plain)
        .imageScale(.small)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .transition(.opacity)
    }

    private func save() {
        board.rename(taskID: task.id, to: draft)
        isEditing = false
    }
}
