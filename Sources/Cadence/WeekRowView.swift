import SwiftUI
import CadenceKit

struct WeekRowView: View {
    @EnvironmentObject private var store: CycleStore
    let index: Int
    let week: Week
    let isCurrent: Bool

    @State private var isEditing = false
    @State private var isHovering = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)

            if isEditing {
                TextField("Week name", text: $draft)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { save() }
                    .onExitCommand { isEditing = false }
                    .onAppear { focused = true }

                Button("Save") { save() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            } else {
                Text(week.name)

                Spacer(minLength: 0)

                if isHovering {
                    Button {
                        draft = week.name
                        isEditing = true
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Rename week")
                }
            }

            if isCurrent {
                Circle()
                    .fill(.tint)
                    .frame(width: 6, height: 6)
                Text("now")
                    .font(.caption2)
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            if isCurrent {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.tint.opacity(0.12))
            }
        }
        .onHover { hovering in isHovering = hovering }
    }

    private func save() {
        store.renameWeek(id: week.id, to: draft)
        isEditing = false
    }
}
