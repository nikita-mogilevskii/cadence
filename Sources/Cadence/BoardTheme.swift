import SwiftUI
import CadenceKit

/// The widget's design tokens.
///
/// One place for the rhythm, so the two surfaces cannot drift. Spacing is on a
/// 4pt grid; type is SF throughout. A desktop widget that reaches for a custom
/// typeface reads as amateur rather than distinctive, so the character has to
/// come from structure instead - which is what the state rail is for.
enum BoardTheme {

    // MARK: Rhythm

    static let panelPadding: CGFloat = 16
    static let sectionGap: CGFloat = 16
    static let rowGap: CGFloat = 2
    static let rowPaddingH: CGFloat = 8
    static let rowPaddingV: CGFloat = 6
    static let panelCorner: CGFloat = 18
    static let rowCorner: CGFloat = 7

    /// Width of the state rail. Thin enough to read as an edge, not a block.
    static let railWidth: CGFloat = 3

    // MARK: Type

    /// The one thing that must be legible from across a desk.
    static let taskName = Font.system(.body).weight(.medium)
    /// Detail, read only when you lean in.
    static let taskDetail = Font.system(.caption2)
    static let bodyText = Font.system(.caption)

    // MARK: Colour

    static func railColor(_ accent: TaskAccent) -> Color {
        switch accent {
        case .working: return .accentColor
        case .review: return .orange
        case .done: return .green
        case .dormant: return .secondary
        }
    }

    /// Rail opacity. Finished and dormant work recedes without disappearing.
    static func railOpacity(_ accent: TaskAccent) -> Double {
        switch accent {
        case .working: return 1
        case .review: return 0.9
        case .done, .dormant: return 0.45
        }
    }
}

/// A quiet uppercase section label - the macOS inspector vernacular.
///
/// These replace dividers. Rules between sections are chrome that competes with
/// content; a label says the same thing and also names what follows.
struct Eyebrow: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.tertiary)
    }
}
