import Foundation

/// One pointer axis of a tracked device: its logical range, how it
/// reports, and the normalized position it has reached. Replaces the
/// seven loose parameters the tracker used to thread through every axis
/// update.
struct PointerAxis {
    let logicalMin: Int
    let logicalMax: Int
    /// Absolute axes report positions and pass through the noise filter;
    /// relative axes report deltas and accumulate.
    let isAbsolute: Bool
    /// True for Y: relative deltas are bottom-up, positions top-down.
    /// Ignored by absolute axes, which already report a top-left origin.
    let invertsRelativeDeltas: Bool
    /// Normalized 0...1, top-left origin; centred until the first value.
    private(set) var position: Double = 0.5
    /// Noise filter for absolute values. Fresh per attach, so a
    /// re-plugged gun starts at its true position.
    private var filter = AxisFilter()

    init(logicalMin: Int, logicalMax: Int, isAbsolute: Bool, invertsRelativeDeltas: Bool) {
        self.logicalMin = logicalMin
        self.logicalMax = logicalMax
        self.isAbsolute = isAbsolute
        self.invertsRelativeDeltas = invertsRelativeDeltas
    }

    /// An axis for a classified element; `invertsRelativeDeltas` is true
    /// for Y.
    init(_ layout: PointerDeviceLayout.Axis, invertsRelativeDeltas: Bool) {
        self.init(logicalMin: layout.logicalMin, logicalMax: layout.logicalMax,
                  isAbsolute: layout.isAbsolute, invertsRelativeDeltas: invertsRelativeDeltas)
    }

    /// Applies one raw value read at `time` (seconds, monotonic). An axis
    /// without a usable logical range ignores every value.
    mutating func apply(_ raw: Int, time: Double) {
        if isAbsolute {
            guard let normalized = AxisNormalizer.absolutePosition(
                raw: raw, logicalMin: logicalMin, logicalMax: logicalMax
            ) else { return }
            position = filter.apply(raw: normalized, time: time)
        } else {
            guard let step = AxisNormalizer.relativeStep(
                raw: raw, logicalMin: logicalMin, logicalMax: logicalMax, inverted: invertsRelativeDeltas
            ) else { return }
            position += step
        }
        position = AxisNormalizer.clamp(position)
    }
}
