import SwiftUI
import CadenceKit

/// Free-form notes. Debounced so a burst of keystrokes is one board write and
/// one file-watch wake-up, not one per character.
struct ScratchpadView: View {
    @EnvironmentObject private var board: BoardStore

    @State private var text = ""
    @State private var saveTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("Notes", systemImage: "text.alignleft")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            TextEditor(text: $text)
                .font(.caption)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 44, maxHeight: 120)
                .focused($focused)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                // A transparent editor on glass has no discoverable edge, so
                // give the field a faint well of its own.
                .background {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.primary.opacity(0.06))
                }
                .onChange(of: text) { _, newValue in scheduleSave(newValue) }
        }
        .padding(.horizontal, 8)
        .onAppear { text = board.scratchpad }
        .onChange(of: board.scratchpad) { _, incoming in
            // An outside write (the CLI, or the other surface) wins only while
            // the user is not typing here, so it cannot eat an edit mid-word.
            if !focused, incoming != text { text = incoming }
        }
    }

    private func scheduleSave(_ value: String) {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            board.setScratchpad(value)
        }
    }
}
