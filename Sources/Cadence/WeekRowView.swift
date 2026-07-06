import SwiftUI
import CadenceKit

struct WeekRowView: View {
    @EnvironmentObject private var store: CycleStore
    let index: Int
    let week: Week
    let isCurrent: Bool

    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .trailing)

            TextField("Week name", text: $draft)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commit() }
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
        .onAppear { draft = week.name }
        .onChange(of: week.name) { _, newName in draft = newName }
    }

    private func commit() {
        store.renameWeek(id: week.id, to: draft)
        draft = week.name // snap back if rename was rejected (e.g. empty)
    }
}
