import AppKit
import CoreText

/// Draws a game's name for the marquee of a cabinet that serves any game.
@MainActor
protocol MarqueePrinting {
    /// Only as large as the name is.
    func image(title: String) -> CGImage?
}

/// Cream letters that glow, as with a tube behind them.
@MainActor
struct MarqueePrintImpl: MarqueePrinting {
    /// In pixels, enough for a 4K display.
    private static let letterHeight = 160.0
    private static let margin = 40.0
    /// Longer names would be cut off by what a texture can be.
    private static let mostCharacters = 60
    private static let ink = CGColor(srgbRed: 1, green: 0.90, blue: 0.68, alpha: 1)
    private static let glow = CGColor(srgbRed: 1, green: 0.42, blue: 0.10, alpha: 0.85)

    func image(title: String) -> CGImage? {
        let font = NSFont.systemFont(ofSize: Self.letterHeight, weight: .black, width: .expanded)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: Self.name(from: title).uppercased(),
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
        CTLineDraw(line, context)
        return context.makeImage()
    }

    /// Without the version, "(World, Rev. B)", and names used elsewhere.
    private static func name(from title: String) -> String {
        let name = title.components(separatedBy: " (")[0].components(separatedBy: " / ")[0]
        return String((name.isEmpty ? title : name).prefix(mostCharacters))
    }
}
