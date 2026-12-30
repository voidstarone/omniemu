import AppKit
import CoreText
import LibretroPlayerLib

/// Draws what is printed on a cabinet's coin slots and above them. The
/// cabinet's picture leaves it out, as it depends on the user's money and
/// language. Sizes are in the cabinet's units.
@MainActor
protocol CoinPanelPrinting {
    /// For the lit part of a slot.
    func lens(price: String, size: CGSize) -> CGImage?
    func heading(size: CGSize) -> CGImage?
}

/// Like the lenses of an arcade's coin door: the price in yellow on orange,
/// over a hand that lets go of a coin.
@MainActor
struct CoinPanelPrintImpl: CoinPanelPrinting {
    /// As sharp as the cabinet is on a 4K display.
    private static let pixelsPerUnit = 400.0
    private static let ink = CGColor(srgbRed: 1, green: 0.90, blue: 0.10, alpha: 1)
    private static let glow = CGColor(srgbRed: 1, green: 0.55, blue: 0, alpha: 0.9)
    private static let cream = CGColor(srgbRed: 0.93, green: 0.86, blue: 0.66, alpha: 1)

    /// Above the slots.
    let words: String

    func lens(price: String, size: CGSize) -> CGImage? { image(size) { draw(price: price, on: $0, in: $1) } }

    func heading(size: CGSize) -> CGImage? {
        image(size) { draw(words, in: $0, weight: .heavy, width: .condensed, color: Self.cream, context: $1) }
    }

    /// Drawn in the cabinet's units, from the top left corner downwards.
    private func image(_ size: CGSize, draw: (CGRect, CGContext) -> Void) -> CGImage? {
        let scale = Self.pixelsPerUnit
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        draw(CGRect(origin: .zero, size: size), context)
        return context.makeImage()
    }

    private func draw(price: String, on lens: CGRect, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        // Shadows are measured in pixels.
        context.setShadow(offset: .zero, blur: lens.width * 0.05 * Self.pixelsPerUnit, color: Self.glow)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { context.endTransparencyLayer() }
        let inner = lens.insetBy(dx: lens.width * 0.15, dy: lens.height * 0.11)
        let label = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.height * 0.32)
        draw(price, in: label, weight: .black, width: .expanded, color: Self.ink, context: context)
        context.setFillColor(Self.ink)
        for line in [0.37, 0.405] {
            context.fill(CGRect(
                x: inner.minX, y: inner.minY + inner.height * line, width: inner.width, height: inner.height * 0.014
            ))
        }
        let side = min(inner.width * 1.08, inner.height * 0.56)
        CoinHand.draw(
            in: CGRect(x: inner.midX - side / 2, y: inner.maxY - side, width: side, height: side), color: Self.ink, context: context
        )
    }

    /// As large as it fits, in the middle.
    private func draw(
        _ text: String, in box: CGRect, weight: NSFont.Weight, width: NSFont.Width, color: CGColor, context: CGContext
    ) {
        let font = NSFont.systemFont(ofSize: 100, weight: weight, width: width)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [.font: font, .init(kCTForegroundColorAttributeName as String): color]
        ))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(box.width / bounds.width, box.height / bounds.height)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.midX, y: box.midY)
        context.scaleBy(x: scale, y: -scale)
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, context)
    }
}

/// A hand that brings a coin at speed.
@MainActor
private enum CoinHand {
    /// Drawn on a square of 100, from the top left.
    static func draw(in box: CGRect, color: CGColor, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: box.width / 100, y: box.height / 100)
        context.setFillColor(color)
        context.addPath(coin)
        context.addPath(fist)
        context.fillPath()
        streaks.forEach(context.addPath)
        context.fillPath()
        context.setBlendMode(.clear)
        gaps.forEach(context.addPath)
        context.fillPath()
    }

    private static let coin: CGPath = {
        var turn = CGAffineTransform(translationX: 34, y: 25).rotated(by: 0.22)
        return CGPath(ellipseIn: CGRect(x: -17, y: -24, width: 34, height: 48), transform: &turn)
    }()

    private static let fist: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 22, y: 42))
        path.addCurve(to: CGPoint(x: 8, y: 66), control1: CGPoint(x: 12, y: 46), control2: CGPoint(x: 6, y: 56))
        path.addCurve(to: CGPoint(x: 30, y: 92), control1: CGPoint(x: 10, y: 80), control2: CGPoint(x: 18, y: 91))
        path.addCurve(to: CGPoint(x: 64, y: 84), control1: CGPoint(x: 42, y: 94), control2: CGPoint(x: 54, y: 92))
        path.addLine(to: CGPoint(x: 66, y: 50))
        path.addCurve(to: CGPoint(x: 44, y: 46), control1: CGPoint(x: 58, y: 47), control2: CGPoint(x: 50, y: 52))
        path.closeSubpath()
        return path
    }()

    /// Between the coin and the thumb, and between the fingers.
    private static let gaps: [CGPath] = [
        gap(from: CGPoint(x: 24, y: 49), to: CGPoint(x: 45, y: 55), bend: 5, width: 3.6),
        gap(from: CGPoint(x: 25, y: 65), to: CGPoint(x: 44, y: 69), bend: 2, width: 3.2),
        gap(from: CGPoint(x: 29, y: 78), to: CGPoint(x: 46, y: 80), bend: 2, width: 3.2),
    ]

    /// The arm, blown into flames.
    private static let streaks: [CGPath] = [(50, 40, 12), (62, 57, 10), (73, 72, 9), (81, 90, 8)].map { start, end, width in
        let (start, end, width) = (Double(start), Double(end), Double(width))
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 52, y: start - width / 2 + 2))
        path.addCurve(
            to: CGPoint(x: 100, y: end), control1: CGPoint(x: 68, y: start - width), control2: CGPoint(x: 82, y: end + width)
        )
        path.addCurve(
            to: CGPoint(x: 52, y: start + width / 2 + 2), control1: CGPoint(x: 84, y: end + width * 1.9),
            control2: CGPoint(x: 70, y: start)
        )
        path.closeSubpath()
        return path
    }

    private static func gap(from: CGPoint, to: CGPoint, bend: Double, width: Double) -> CGPath {
        let path = CGMutablePath()
        path.move(to: from)
        path.addQuadCurve(to: to, control: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2 + bend))
        return path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
}
