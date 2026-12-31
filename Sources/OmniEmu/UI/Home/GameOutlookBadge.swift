import SwiftUI

/// How the game will likely run, in a line; a click tells where that is from.
struct GameOutlookBadge: View {
    let outlook: GameOutlook
    @State private var showsExplanation = false

    var body: some View {
        Button { showsExplanation.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: outlook.symbolName).foregroundStyle(outlook.color)
                Text(outlook.summary)
                Image(systemName: "info.circle").opacity(0.55)
            }
            .font(.system(size: 12.5, weight: .medium))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(outlook.explanation)
        .popover(isPresented: $showsExplanation, arrowEdge: .bottom) { GameOutlookExplanation(outlook: outlook) }
    }
}

struct GameOutlookExplanation: View {
    let outlook: GameOutlook

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(outlook.summary) } icon: {
                Image(systemName: outlook.symbolName).foregroundStyle(outlook.color)
            }
            .font(.headline)
            Text(outlook.explanation).fixedSize(horizontal: false, vertical: true)
            if let list = outlook.list {
                Link(String(localized: "Open Compatibility List"), destination: list.website)
            }
        }
        .font(.system(size: 12))
        .frame(width: 280, alignment: .leading)
        .padding(14)
    }
}

private extension GameOutlook {
    /// Shapes differ too, for those who do not tell the colors apart.
    var symbolName: String {
        switch level {
        case .perfect, .playable: speed == .slow ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
        case .flawed: "exclamationmark.triangle.fill"
        case .menus, .broken: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch level {
        case .perfect, .playable: speed == .slow ? .orange : .green
        case .flawed: .orange
        case .menus, .broken: .red
        }
    }
}
