import Foundation

/// How the picture is drawn on the screen. Raw values are kept in the
/// user's settings.
public enum PictureFilter: String, CaseIterable, Sendable {
    case pixels, smooth, scanlines, crt, curvedCRT, lcd

    public var title: String {
        switch self {
        case .pixels: String(localized: "Sharp Pixels")
        case .smooth: String(localized: "Smooth")
        case .scanlines: String(localized: "Scanlines")
        case .crt: "CRT"
        case .curvedCRT: String(localized: "CRT, Curved Glass")
        case .lcd: String(localized: "LCD Grid")
        }
    }

    /// Bent glass moves the picture away from where a light gun points.
    public func drawn(withGuns usesGuns: Bool) -> PictureFilter {
        usesGuns && self == .curvedCRT ? .crt : self
    }

    /// The lines a television showed for a picture of `height` rows. Cores
    /// that draw in high resolution, and interlaced games, have a multiple.
    public static func televisionLines(height: Int) -> Int {
        guard height > 0 else { return 1 }
        return height / max(1, Int((Double(height) / 240).rounded()))
    }
}
