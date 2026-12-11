import Foundation

/// Velocity-adaptive low-pass filter (one-euro filter) for noisy absolute
/// axis values. Slow aim is smoothed tightly; fast sweeps pass through
/// with little lag because the cutoff rises with measured speed.
struct AxisFilter {
    /// Cutoff at rest, Hz. Lower = smoother crosshair on fine aim.
    private let minCutoff: Double
    /// Speed gain: how much the cutoff rises per unit of filtered
    /// derivative. Higher = less lag on flicks, more noise let through.
    private let beta: Double
    /// Cutoff of the derivative low-pass, Hz. Higher = noisier speed
    /// estimate but faster response to direction changes.
    private let derivativeCutoff: Double

    private var filtered: Double?
    private var previousRaw: Double?
    private var previousTime: Double?
    private var previousDerivative: Double = 0

    init(minCutoff: Double = 1.0, beta: Double = 0.4, derivativeCutoff: Double = 1.0) {
        self.minCutoff = minCutoff
        self.beta = beta
        self.derivativeCutoff = derivativeCutoff
    }

    /// Returns the filtered value for one raw sample. The first sample
    /// after init/reset passes through unchanged so a fresh device starts
    /// at its true position instead of easing in from 0.
    mutating func apply(raw: Double, time: Double) -> Double {
        guard let filtered, let previousRaw, let previousTime else {
            self.filtered = raw
            self.previousRaw = raw
            self.previousTime = time
            self.previousDerivative = 0
            return raw
        }
        var dt = time - previousTime
        dt = Swift.min(Swift.max(dt, 1.0 / 1000.0), 0.1)
        let derivative = lowPass(value: (raw - previousRaw) / dt,
                                 previous: previousDerivative,
                                 dt: dt, cutoff: derivativeCutoff)
        let cutoff = minCutoff + beta * abs(derivative)
        let result = lowPass(value: raw, previous: filtered, dt: dt, cutoff: cutoff)
        self.filtered = result
        self.previousRaw = raw
        self.previousTime = time
        self.previousDerivative = derivative
        return result
    }

    /// Exponential low-pass with a time-constant derived from the cutoff,
    /// so results are independent of the sample rate.
    private func lowPass(value: Double, previous: Double, dt: Double, cutoff: Double) -> Double {
        let alpha = 1.0 - exp(-2.0 * Double.pi * cutoff * dt)
        return previous + alpha * (value - previous)
    }
}
