/// Brings a core's stereo sound to one rate, without holding any of it back.
public struct SoundResampler: Sendable {
    private let outputRate: Double
    /// Position of the next output frame, in input frames after `previous`.
    private var position = 0.0
    private var previous: (left: Float, right: Float) = (0, 0)

    public init(outputRate: Double) { self.outputRate = outputRate }

    /// `samples` are interleaved, and so is what comes back.
    public mutating func resample(_ samples: [Int16], inputRate: Double, volume: Float = 1) -> [Int16] {
        guard inputRate > 0 else { return [] }
        let step = inputRate / outputRate
        var output: [Int16] = []
        output.reserveCapacity(Int(Double(samples.count) / step) + 4)
        for index in stride(from: 0, to: samples.count - 1, by: 2) {
            let next = (left: Float(samples[index]), right: Float(samples[index + 1]))
            while position < 1 {
                let weight = Float(position)
                output.append(Int16((previous.left + (next.left - previous.left) * weight) * volume))
                output.append(Int16((previous.right + (next.right - previous.right) * weight) * volume))
                position += step
            }
            position -= 1
            previous = next
        }
        return output
    }
}
