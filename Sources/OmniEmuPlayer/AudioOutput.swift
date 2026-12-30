import AVFoundation
import LibretroPlayerLib

/// Where the game's sound goes.
@MainActor
protocol SoundPlaying: AnyObject {
    /// From 0 to 1.
    var volume: Float { get set }
    func start()
    func stop()
    /// Interleaved stereo. `inputRate` is the rate the core produces it at
    /// right now, its speed included.
    func play(_ samples: [Int16], inputRate: Double)
}

/// Plays the pipeline on the default output device. A Mac without one, or
/// a failing one, plays the game silently.
@MainActor
final class AudioOutput: SoundPlaying {
    private static let sampleRate = 48_000.0

    private let pipeline = AudioPipeline(outputRate: sampleRate)
    private let engine = AVAudioEngine()
    private var configurationObserver: NSObjectProtocol?

    /// From 0 to 1.
    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    private let notifications: NotificationCenter

    /// `pan` is where the sound comes from, from -1 (left) to 1.
    init(notifications: NotificationCenter, pan: Float) {
        self.notifications = notifications
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else { return }
        let source = Self.makeSource(pipeline, format: format)
        engine.attach(source)
        // The mixer converts to whatever rate the device runs at.
        engine.connect(source, to: engine.mainMixerNode, format: format)
        source.pan = pan
    }

    func start() {
        // The engine stops by itself when the output device changes.
        configurationObserver = notifications.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.startEngine() }
        }
        startEngine()
    }

    func stop() {
        if let configurationObserver { notifications.removeObserver(configurationObserver) }
        configurationObserver = nil
        engine.stop()
    }

    func play(_ samples: [Int16], inputRate: Double) { pipeline.write(samples, inputRate: inputRate) }

    private func startEngine() {
        do {
            try engine.start()
        } catch {
            NSLog("OmniEmuPlayer: no sound: %@", error.localizedDescription)
        }
    }

    /// Nonisolated so the render block, which runs on the audio thread, does
    /// not inherit the main actor.
    private nonisolated static func makeSource(_ pipeline: AudioPipeline, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            guard buffers.count == 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            pipeline.read(left: left, right: right, frames: Int(frameCount))
            return noErr
        }
    }
}
