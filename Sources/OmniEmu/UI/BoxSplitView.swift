import SwiftUI

/// A front or back in Get Info's media editor, with a line to drag to where
/// its spine begins.
struct BoxSplitView: View {
    let draft: GameMediaModel.SplitDraft
    let onCancel: () -> Void
    /// Given the line, as a share of the picture's width.
    let onSplit: (CGFloat) -> Void

    @State private var line: CGFloat
    @FocusState private var isFocused: Bool

    private static let largest = CGSize(width: 760, height: 540)
    /// Keeps the line, and something to grab it by, inside the picture.
    private static let lines: ClosedRange<CGFloat> = 0.005 ... 0.995
    private static let space = "picture"

    init(draft: GameMediaModel.SplitDraft, onCancel: @escaping () -> Void, onSplit: @escaping (CGFloat) -> Void) {
        self.draft = draft
        self.onCancel = onCancel
        self.onSplit = onSplit
        _line = State(initialValue: Self.clamped(draft.line))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Drag the line to the edge of the spine. The narrow part becomes the spine."))
                .fixedSize(horizontal: false, vertical: true)
            picture.frame(maxWidth: .infinity)
            HStack {
                Spacer()
                Button(String(localized: "Cancel"), role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(String(localized: "Split")) { onSplit(line) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 420)
        .onAppear { isFocused = true }
    }

    private var picture: some View {
        let size = Self.fitted(draft.picture.size)
        return Image(nsImage: draft.picture)
            .resizable()
            .frame(width: size.width, height: size.height)
            .overlay(alignment: isSpineLeft ? .leading : .trailing) {
                Color.accentColor.opacity(0.3).frame(width: size.width * min(line, 1 - line))
            }
            .overlay(alignment: .topLeading) { handle(in: size) }
            .contentShape(Rectangle())
            .coordinateSpace(.named(Self.space))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                    .onChanged { line = Self.clamped($0.location.x / size.width) }
            )
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onMoveCommand { direction in
                switch direction {
                case .left: move(by: -1 / size.width)
                case .right: move(by: 1 / size.width)
                default: break
                }
            }
            .accessibilityElement()
            .accessibilityLabel(MediaSlot.boxSpine.label)
            .accessibilityValue(Text(min(line, 1 - line), format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { move(by: $0 == .increment ? 0.01 : -0.01) }
    }

    /// White between black, to be seen on any picture.
    private func handle(in size: CGSize) -> some View {
        Rectangle().fill(.white).frame(width: 2)
            .padding(.horizontal, 1).background(.black.opacity(0.7))
            .frame(height: size.height)
            .offset(x: size.width * line - 2)
            .allowsHitTesting(false)
    }

    private var isSpineLeft: Bool { BoxSplit.spineSide(line: line, usualSide: draft.usualSide) == .left }

    private func move(by distance: CGFloat) { line = Self.clamped(line + distance) }

    private static func clamped(_ line: CGFloat) -> CGFloat { min(max(line, lines.lowerBound), lines.upperBound) }

    private static func fitted(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return largest }
        let scale = min(largest.width / size.width, largest.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
