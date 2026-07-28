import SwiftUI
import CadenceKit

/// Shows the assistant's two sentences. Phase 4 generates them; until then this
/// renders whatever `cadence nudge set` last wrote, and an invitation otherwise.
struct NudgeView: View {
    @EnvironmentObject private var board: BoardStore

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Label("Assistant", systemImage: "sparkles")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if let nudge = board.nudge {
                Text(nudge.text)
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Text("via \(nudge.provider) · \(TaskPresentation.age(from: nudge.generatedAt, to: Date()))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                Text("Nothing yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}
