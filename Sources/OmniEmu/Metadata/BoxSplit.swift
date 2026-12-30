import CoreGraphics
import Foundation

/// A picture of a front or back with the spine next to it, cut in two along a
/// vertical line: the narrow part is the spine.
struct BoxSplit: Equatable, Sendable {
    /// The front or the back.
    let face: Data
    let spine: Data

    /// Widths per height a spine may have where one is looked for.
    private static let spineWidths: ClosedRange<CGFloat> = 0.03 ... 0.2

    /// - Parameter line: from the left, as a share of the picture's width.
    /// Nil when the picture cannot be read or the line leaves nothing on a side.
    init?(cutting picture: Data, at line: CGFloat, usualSide: BoxSeam.Side) {
        guard let image = ImageShrinker.image(from: picture),
              let parts = Self.parts(of: CGSize(width: image.width, height: image.height), line: line, usualSide: usualSide),
              let face = image.cropping(to: parts.face).flatMap(ImageShrinker.png),
              let spine = image.cropping(to: parts.spine).flatMap(ImageShrinker.png) else { return nil }
        self.face = face
        self.spine = spine
    }

    static func parts(of size: CGSize, line: CGFloat, usualSide: BoxSeam.Side) -> (face: CGRect, spine: CGRect)? {
        let column = (size.width * line).rounded()
        guard column >= 1, column <= size.width - 1 else { return nil }
        let left = CGRect(x: 0, y: 0, width: column, height: size.height)
        let right = CGRect(x: column, y: 0, width: size.width - column, height: size.height)
        return spineSide(line: line, usualSide: usualSide) == .left ? (face: right, spine: left) : (face: left, spine: right)
    }

    /// - Parameter usualSide: decides when both parts are as wide.
    static func spineSide(line: CGFloat, usualSide: BoxSeam.Side) -> BoxSeam.Side {
        if line == 0.5 { return usualSide }
        return line < 0.5 ? .left : .right
    }

    /// Where the line starts out: at the printed edge of a spine on its usual
    /// side, or else where a spine of the usual depth would end.
    /// - Parameter spineDepth: the spine's width per height of the picture.
    static func suggestedLine(for picture: Data, usualSide: BoxSeam.Side, spineDepth: CGFloat) -> CGFloat? {
        guard let image = ImageShrinker.image(from: picture), image.width > 0, image.height > 0 else { return nil }
        let depth = BoxSeam(image)?.spineWidth(at: usualSide, within: spineWidths) ?? spineDepth
        let share = min(depth * CGFloat(image.height) / CGFloat(image.width), 0.5)
        return usualSide == .left ? share : 1 - share
    }
}
