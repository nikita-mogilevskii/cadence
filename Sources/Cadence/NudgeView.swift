import SwiftUI
import CadenceKit

/// Shows the assistant's two sentences. Phase 4 generates them; until then this
/// renders whatever `cadence nudge set` last wrote.
///
/// The eyebrow lives in the parent, so this is only the content: one job each.
struct NudgeView: View {
    @EnvironmentObject private var board: BoardStore

    var body: some View {
        if let nudge = board.nudge {
            VStack(alignment: .leading, spacing: 3) {
                Text(nudge.text)
                    .font(BoardTheme.bodyText)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(nudge.provider) · \(TaskPresentation.age(from: nudge.generatedAt, to: Date()))")
                    .font(BoardTheme.taskDetail)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No read on your work yet.")
                .font(BoardTheme.bodyText)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
