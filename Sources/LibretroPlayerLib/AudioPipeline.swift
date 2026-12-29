import CLibretro

/// Carries a core's sound to the audio device. The core side resamples to
/// the device rate and nudges the pitch (at most 0.5%, inaudible) to keep
/// the buffer near its target, since the display that paces the game and
/// the audio device run on separate clocks.
///
/// `write` belongs to the emulation thread and `read` to the audio thread;
/// the ring between them is the only state they share.
public final class AudioPipeline: @unchecked Sendable {
    private static let maximumNudge = 0.005
    private static let targetLatency = 0.05

    private let ring: OpaquePointer
    private let outputRate: Double
    private let targetFrames: Double

    // Emulation thread only.
    /// Position of the next output frame, in input frames after `previous`.
    private var position = 0.0
    private var previous: (left: Float, right: Float) = (0, 0)
    private var output: [Float] = []

    public init(outputRate: Double) {
        self.outputRate = outputRate
        targetFrames = outputRate * Self.targetLatency
        guard let ring = omniemu_audio_ring_create(Int(targetFrames * 3)) else {
            fatalError("out of memory for the audio buffer")
        }
        self.ring = ring
        // Starting at the target keeps the first frames from underrunning.
        let silence = [Float](repeating: 0, count: Int(targetFrames) * 2)
        _ = omniemu_audio_ring_write(ring, silence, Int(targetFrames))
    }

    deinit { omniemu_audio_ring_destroy(ring) }

    /// Frames waiting to be played.
    public var bufferedFrames: Int { omniemu_audio_ring_count(ring) }

    /// Queues interleaved stereo samples. `inputRate` is the rate the core
    /// produces them at right now, its speed included.
    public func write(_ samples: [Int16], inputRate: Double) {
        guard inputRate > 0, samples.count >= 2 else { return }
        let error = (Double(bufferedFrames) - targetFrames) / targetFrames
        let nudge = 1 + min(max(error, -1), 1) * Self.maximumNudge
        let step = inputRate / outputRate * nudge

        output.removeAll(keepingCapacity: true)
        for index in stride(from: 0, to: samples.count - 1, by: 2) {
            let next = (left: Float(samples[index]) / 32768, right: Float(samples[index + 1]) / 32768)
            while position < 1 {
                let weight = Float(position)
                output.append(previous.left + (next.left - previous.left) * weight)
                output.append(previous.right + (next.right - previous.right) * weight)
                position += step
            }
            position -= 1
            previous = next
        }
        _ = omniemu_audio_ring_write(ring, output, output.count / 2)
    }

    /// Realtime-safe. Missing frames play as silence.
    public func read(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        _ = omniemu_audio_ring_read(ring, left, right, frames)
    }
}
