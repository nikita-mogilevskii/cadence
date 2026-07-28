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
