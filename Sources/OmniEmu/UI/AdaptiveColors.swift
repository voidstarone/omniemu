import AppKit
import SwiftUI

extension NSColor {
    /// A colour that follows the appearance it is drawn in.
    static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.isDark ? dark : light }
    }

    static func gray(_ white: CGFloat, alpha: CGFloat = 1) -> NSColor {
        NSColor(calibratedWhite: white, alpha: alpha)
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

/// OmniEmu's own colours in the library. Everything else uses the system's.
enum LibraryColors {
    static let background = NSColor.adaptive(light: .gray(0.97), dark: .gray(0.09))
    /// Also the one below a game.
    static let statusBar = NSColor.adaptive(light: .gray(0.93), dark: .gray(0.11))
    /// A cover there is no picture of.
    static let plainCover = NSColor.adaptive(light: .gray(0.86), dark: .gray(0.16))
    static let coverShadow = NSColor.adaptive(light: .gray(0, alpha: 0.6), dark: .black)
}

/// Home's shelves and the game pages.
enum HomeColors {
    static let background = color(light: Color(white: 0.97), dark: Color(white: 0.09))
    /// Until there is a picture of the game.
    static let backdrop = color(light: Color(white: 0.9), dark: Color(white: 0.13))
    /// A cover there is no picture of.
    static let plainCover = color(light: Color(white: 0.86), dark: Color(white: 0.16))
    /// Of a box whose picture is being made.
    static let stillPlaceholder = color(light: Color(white: 0.86), dark: .black)
    static let hairline = color(light: .black.opacity(0.1), dark: .white.opacity(0.07))
    static let stepCard = color(light: .black.opacity(0.04), dark: .white.opacity(0.06))
    static let star = color(light: .orange, dark: .yellow)
    static let shelfShadow = color(light: .black.opacity(0.35), dark: .black.opacity(0.5))
    static let pageShadow = color(light: .black.opacity(0.4), dark: .black.opacity(0.6))

    // MARK: A game's page, whose text stands on a picture of the game

    static let backdropShade = color(light: .clear, dark: .black.opacity(0.18))
    /// Behind the text only; dark pictures need more than a shade there.
    static let backdropFog = color(light: Color(white: 0.97).opacity(0.8), dark: .clear)
    static let zoomShade = color(light: .black.opacity(0.2), dark: .black.opacity(0.35))
    static let titleGlow = color(light: .white.opacity(0.7), dark: .black.opacity(0.6))
    static let summary = color(light: .black.opacity(0.8), dark: .white.opacity(0.85))
    static let mainButton = color(light: Color(white: 0.12), dark: .white)
    static let mainButtonText = color(light: .white, dark: .black)
    static let button = color(light: .black.opacity(0.1), dark: .white.opacity(0.14))
    static let buttonText = color(light: .black, dark: .white)

    private static func color(light: Color, dark: Color) -> Color {
        Color(nsColor: .adaptive(light: NSColor(light), dark: NSColor(dark)))
    }
}

/// The setup assistant's see-through boxes.
enum SetupColors {
    static let panel = NSColor.adaptive(light: NSColor(white: 1, alpha: 0.78), dark: NSColor(white: 0.12, alpha: 0.82))
    static let inset = NSColor.adaptive(light: NSColor(white: 1, alpha: 0.55), dark: NSColor(white: 0, alpha: 0.35))
    static let border = NSColor.adaptive(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.12))
    static let tableBorder = NSColor.adaptive(light: NSColor(white: 0, alpha: 0.15), dark: NSColor(white: 1, alpha: 0.15))
    static let evenRow = NSColor.adaptive(light: NSColor(white: 0, alpha: 0.05), dark: NSColor(white: 0, alpha: 0.15))
    static let oddRow = NSColor.adaptive(light: NSColor(white: 1, alpha: 0.4), dark: NSColor(white: 1, alpha: 0.03))
    static let productName = NSColor.adaptive(light: NSColor(red: 0.12, green: 0.16, blue: 0.34, alpha: 1), dark: .white)
    static let buttonEdge = NSColor.adaptive(light: NSColor(white: 0, alpha: 0.3), dark: NSColor(white: 0, alpha: 0.6))
    static let disabledButtonText = NSColor.adaptive(light: NSColor(white: 1, alpha: 0.8), dark: NSColor(white: 1, alpha: 0.4))
}
