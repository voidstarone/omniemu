import Foundation

/// How the picture is drawn on the screen. Raw values are kept in the
/// user's settings. New filters go last: the order numbers their shortcuts.
public enum PictureFilter: String, CaseIterable, Codable, Sendable {
    case pixels, smooth, scanlines, crt, curvedCRT, lcd
    case lottes, hyllian, apertureGrille, slotMask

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
