import CoreGraphics
import Foundation

/// How the back of a case is printed, which tells where a scan of it may show
/// the spine as well.
enum BoxBackLayout: Hashable, Sendable {
    /// The inlay of a CD case, folded up into a spine at both ends.
    case inlay
    /// Part of a sleeve, with the spine on its right.
    /// - Parameter aspect: width per height of the cover, and so of the back.
    case sleeve(aspect: CGFloat)
}

/// A scan of a back that shows the spine too, cut into the two.
struct BoxBackScan: Equatable, Sendable {
    let back: Data
    let spine: Data

    /// Inlays are about 151 by 118 mm laid flat, with 6.5 of that for either
    /// spine. Lengths here are per height, as measured on LaunchBox's scans.
    private static let flatInlayAspects: ClosedRange<CGFloat> = 1.245 ... 1.36
    private static let inlayBackAspect: CGFloat = 1.165
    /// Wider ones, of some PlayStation games, have wider spines.
    private static let wideInlayAspect: CGFloat = 1.315
    private static let wideInlaySpine: CGFloat = 0.102
    /// How far an edge may be from where a spine is expected.
    private static let inlayTolerance: CGFloat = 0.012
    /// European Dreamcast cases have a single spine, on the right.
    private static let singleSpineWidths: ClosedRange<CGFloat> = 0.11 ... 0.14
    /// Of the rows: that spine and the bottom of the back are both blue.
    private static let singleSpineShare = 0.65

    /// How much wider than the cover a back with a spine is, per height.
    private static let sleeveExcess: ClosedRange<CGFloat> = 0.05 ... 0.13
    private static let sleeveSpineWidths: ClosedRange<CGFloat> = 0.05 ... 0.12

    /// Nil when the picture shows only the back.
    init?(separating picture: Data, layout: BoxBackLayout) {
        guard let image = ImageShrinker.image(from: picture), let sides = Self.sides(of: image, layout: layout),
              let back = image.cropping(to: sides.back).flatMap(ImageShrinker.png),
              let spine = image.cropping(to: sides.spine).flatMap(ImageShrinker.png) else { return nil }
        self.back = back
        self.spine = spine
    }

    /// The spine is the one at the right of the back: seen from the front, it
    /// is on the left of the box.
    private static func sides(of image: CGImage, layout: BoxBackLayout) -> (back: CGRect, spine: CGRect)? {
        let (width, height) = (CGFloat(image.width), CGFloat(image.height))
        guard height > 0 else { return nil }
        let left: CGFloat, spine: CGFloat
        switch layout {
        case .inlay:
            guard flatInlayAspects.contains(width / height) else { return nil }
            let spines = inlaySpines(in: image)
            left = (spines.left * height).rounded()
            spine = (spines.right * height).rounded()
        case .sleeve(let aspect):
            // Special editions came in wider boxes, so the shape is not enough.
            guard sleeveExcess.contains(width / height - aspect), 
                  let seam = BoxSeam(image)?.spineWidth(at: .right, within: sleeveSpineWidths) else { return nil }
            spine = (seam * height).rounded()
            left = 0
        }
        guard spine >= 1, width - left - spine >= 1 else { return nil }
        return (
            back: CGRect(x: left, y: 0, width: width - left - spine, height: height),
            spine: CGRect(x: width - spine, y: 0, width: spine, height: height)
        )
    }

    /// The widths per height: at the printed edges, or else where they are
    /// expected.
    private static func inlaySpines(in image: CGImage) -> (left: CGFloat, right: CGFloat) {
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let isWide = aspect > wideInlayAspect
        let expected = isWide ? wideInlaySpine : (aspect - inlayBackAspect) / 2
        let widths = expected - inlayTolerance ... expected + inlayTolerance
        guard let seam = BoxSeam(image) else { return (expected, expected) }
        let left = seam.spineWidth(at: .left, within: widths)
        let right = seam.spineWidth(at: .right, within: widths)
        if left == nil, right == nil, !isWide,
           let single = seam.spineWidth(at: .right, within: singleSpineWidths, minimumShare: singleSpineShare) {
            return (0, single)
        }
        return (left ?? expected, right ?? expected)
    }
}

/// Finds the edge between a back and a spine printed next to it: nothing on
/// a back runs from top to bottom that close to its side.
struct BoxSeam {
    enum Side { case left, right }

    /// Rows the picture is reduced to.
    private static let rows = 400
    /// Of 255, in any colour.
    private static let step = 24
    /// Of the rows. Real spines had 0.88 and more, backs alone up to 0.76.
    static let usualShare = 0.8

    private let columns: Int
    private let pixels: [UInt8]

    init?(_ image: CGImage) {
        guard image.height > 0 else { return nil }
        columns = Int((CGFloat(image.width) * CGFloat(Self.rows) / CGFloat(image.height)).rounded())
        guard columns > 0, let pixels = Self.pixels(of: image, columns: columns) else { return nil }
        self.pixels = pixels
    }

    /// Width of the spine per height of the picture; nil without one.
    /// - Parameter minimumShare: of the rows that show the edge.
    func spineWidth(at side: Side, within widths: ClosedRange<CGFloat>, minimumShare: Double = usualShare) -> CGFloat? {
        let nearest = Int((widths.lowerBound * CGFloat(Self.rows)).rounded())
        let farthest = Int((widths.upperBound * CGFloat(Self.rows)).rounded())
        guard nearest >= 3, farthest + 3 <= columns else { return nil }
        let shares = (nearest ... farthest).map { width in
            (width: width, share: share(at: side == .left ? width : columns - width))
        }
        guard let best = shares.map(\.share).max(), best >= minimumShare else { return nil }
        // A sharp edge shows in every column that has it between its two sides.
        let edges = shares.filter { $0.share == best }.map(\.width)
        return CGFloat(edges[edges.count / 2]) / CGFloat(Self.rows)
    }

    /// Of the rows with a step in colour at the column.
    private func share(at column: Int) -> Double {
        Double((0 ..< Self.rows).count { hasStep(row: $0, at: column) }) / Double(Self.rows)
    }

    /// Compares two pixels on either side, leaving out the blurred edge.
    private func hasStep(row: Int, at column: Int) -> Bool {
        (0 ..< 3).contains { colour in
            func value(_ column: Int) -> Int { Int(pixels[(row * columns + column) * 4 + colour]) }
            return abs(value(column - 3) + value(column - 2) - value(column + 1) - value(column + 2)) > 2 * Self.step
        }
    }

    private static func pixels(of image: CGImage, columns: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        return isDrawn ? pixels : nil
    }
}
