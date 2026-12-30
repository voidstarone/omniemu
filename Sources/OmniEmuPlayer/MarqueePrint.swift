import AppKit
import CoreText

/// Draws the words for a cabinet's marquee.
@MainActor
protocol MarqueePrinting {
    /// Only as large as the words are.
    func image(text: String) -> CGImage?
}

/// Cream letters that glow, as with a tube behind them, in a dark outline that
/// sets them off from a bright marquee.
@MainActor
struct MarqueePrintImpl: MarqueePrinting {
    /// In pixels, enough for a 4K display.
    private static let letterHeight = 160.0
    private static let margin = 40.0
    /// Longer texts would be cut off by what a texture can be.
    private static let mostCharacters = 60
    private static let ink = CGColor(srgbRed: 1, green: 0.90, blue: 0.68, alpha: 1)
    private static let edge = CGColor(srgbRed: 0.10, green: 0.03, blue: 0.05, alpha: 1)
    private static let edgeWidth = 26.0
    private static let glow = CGColor(srgbRed: 1, green: 0.42, blue: 0.10, alpha: 0.85)

    func image(text: String) -> CGImage? {
        let font = NSFont.systemFont(ofSize: Self.letterHeight, weight: .black, width: .expanded)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: String(text.prefix(Self.mostCharacters)),
            attributes: [.font: font, .init(kCTForegroundColorAttributeName as String): Self.ink, .kern: 6]
        ))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard bounds.width > 0, bounds.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int(bounds.width + Self.margin * 2), height: Int(bounds.height + Self.margin * 2),
                  bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.setShadow(offset: .zero, blur: Self.margin * 0.8, color: Self.glow)
        context.textPosition = CGPoint(x: Self.margin - bounds.minX, y: Self.margin - bounds.minY)
        context.setTextDrawingMode(.stroke)
        context.setStrokeColor(Self.edge)
        context.setLineWidth(Self.edgeWidth)
        context.setLineJoin(.round)
        CTLineDraw(line, context)
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setTextDrawingMode(.fill)
        context.textPosition = CGPoint(x: Self.margin - bounds.minX, y: Self.margin - bounds.minY)
        CTLineDraw(line, context)
        return context.makeImage()
    }
}
