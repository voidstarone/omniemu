/// Puts the sound of two linked boards together, each at its side.
public struct SeatMixer: Sendable {
    /// Values of the other board that may wait; more would only be heard late.
    private static let mostWaiting = 8_000

    private var waiting: [Int16] = []

    public init() {}

    /// The other board's sound, which comes a little later than the own.
    public mutating func add(_ samples: [Int16]) {
        waiting += samples
        let excess = waiting.count - Self.mostWaiting
        // Whole frames, or left and right would swap.
        if excess > 0 { waiting.removeFirst(excess + excess % 2) }
    }

    /// As much as `own`, silent where the other board has nothing yet.
    public mutating func mix(_ own: [Int16], pan: Float, otherPan: Float) -> [Int16] {
        let taken = min(own.count, waiting.count)
        defer { waiting.removeFirst(taken) }
        return own.indices.map { index in
            let isLeft = index.isMultiple(of: 2)
            let other = index < taken ? Float(waiting[index]) * Self.gain(isLeft: isLeft, pan: otherPan) : 0
            return Int16(clamping: Int(Float(own[index]) * Self.gain(isLeft: isLeft, pan: pan) + other))
        }
    }

    /// `pan` is from -1 (left) to 1.
    private static func gain(isLeft: Bool, pan: Float) -> Float { min(1, isLeft ? 1 - pan : 1 + pan) }
}
