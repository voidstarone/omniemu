import Foundation

/// The arithmetic that turns a raw HID axis value into a normalized
/// cursor coordinate (0...1, top-left origin). Pure; `PointerAxis` adds
/// the per-axis state (position, noise filter).
enum AxisNormalizer {
    /// Scale applied to relative axis deltas before normalizing.
    static let relativeDeltaScale: Double = 0.004

    /// An absolute axis value mapped onto its logical range: `logicalMin`
    /// gives 0, `logicalMax` gives 1. Not clamped, not filtered. Nil for
    /// an element without a usable range.
    static func absolutePosition(raw: Int, logicalMin: Int, logicalMax: Int) -> Double? {
        let minimum = Double(logicalMin)
        let maximum = Double(logicalMax)
        guard maximum > minimum else { return nil }
        return (Double(raw) - minimum) / (maximum - minimum)
    }

    /// How far one relative delta moves the normalized position. HID
    /// relative deltas are bottom-up (positive Y = up) while positions use
    /// a top-left origin, so the Y axis passes `inverted: true`. Nil for
    /// an element without a usable range.
    static func relativeStep(raw: Int, logicalMin: Int, logicalMax: Int, inverted: Bool) -> Double? {
        let minimum = Double(logicalMin)
        let maximum = Double(logicalMax)
        guard maximum > minimum else { return nil }
        let scale = relativeDeltaScale / (maximum - minimum)
        return Double(raw) * scale * (inverted ? -1 : 1)
    }

    static func clamp(_ position: Double) -> Double {
        Swift.min(Swift.max(position, 0), 1)
    }
}
