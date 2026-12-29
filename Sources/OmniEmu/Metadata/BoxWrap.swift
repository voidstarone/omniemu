import CoreGraphics
import Foundation

/// The sides of a box, cut out of one picture of its whole cover laid flat:
/// the back on the left, the spine, and the front on the right.
struct BoxWrap: Equatable, Sendable {
    let front: Data
    let back: Data
    let spine: Data

    /// Width per height a picture needs to have two sides next to each other.
    private static let minimumAspect: CGFloat = 1.15

    /// - Parameter spineDepth: the spine's width per height of the picture.
    /// Nil when the picture is not one of a whole cover.
    init?(cutting picture: Data, spineDepth: CGFloat) {
        guard let image = ImageShrinker.image(from: picture),
              let sides = Self.sides(of: CGSize(width: image.width, height: image.height), spineDepth: spineDepth) else { return nil }
        func cut(_ rect: CGRect) -> Data? { image.cropping(to: rect).flatMap(ImageShrinker.png) }
        guard let front = cut(sides.front), let back = cut(sides.back), let spine = cut(sides.spine) else { return nil }
        self.front = front
        self.back = back
        self.spine = spine
    }

    static func sides(of size: CGSize, spineDepth: CGFloat) -> (back: CGRect, spine: CGRect, front: CGRect)? {
        guard size.height > 0, size.width / size.height >= minimumAspect else { return nil }
        let spine = (size.height * spineDepth).rounded()
        let side = ((size.width - spine) / 2).rounded(.down)
        guard spine >= 1, side >= 1 else { return nil }
        return (
            back: CGRect(x: 0, y: 0, width: side, height: size.height),
            spine: CGRect(x: side, y: 0, width: size.width - 2 * side, height: size.height),
            front: CGRect(x: size.width - side, y: 0, width: side, height: size.height)
        )
    }
}
