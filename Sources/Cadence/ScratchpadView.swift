import SwiftUI
import CadenceKit

/// Free-form notes. Debounced so a burst of keystrokes is one board write and
/// one file-watch wake-up, not one per character.
///
/// The eyebrow lives in the parent; this is only the field.
struct ScratchpadView: View {
    @EnvironmentObject private var board: BoardStore

    @State private var text = ""
    @State private var saveTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(BoardTheme.bodyText)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 46, maxHeight: 116)
            .focused($focused)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            // A transparent editor on glass has no discoverable edge, so give
            // the field a faint well. It brightens on focus rather than
            // showing a ring: a ring competes with the rails.
            .background {
                RoundedRectangle(cornerRadius: BoardTheme.rowCorner, style: .continuous)
                    .fill(.primary.opacity(focused ? 0.09 : 0.05))
            }
            .animation(.easeOut(duration: 0.15), value: focused)
            .onChange(of: text) { _, newValue in scheduleSave(newValue) }
            .onAppear { text = board.scratchpad }
            .onChange(of: board.scratchpad) { _, incoming in
                // An outside write (the CLI, or the other surface) wins only
                // while the user is not typing here, so it cannot eat an edit
                // mid-word.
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
