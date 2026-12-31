import CLibretro
import Foundation
import os

/// Where the sound of a real microphone comes from.
public protocol MicrophoneReading: AnyObject, Sendable {
    /// Samples per second.
    var sampleRate: Int { get }
    /// Fills in what was heard since the last call and returns how many
    /// samples that is. Called on any thread, and never waits.
    func read(into samples: UnsafeMutableBufferPointer<Int16>) -> Int
}

/// Keeps what a microphone hears until the core asks for it. The microphone
/// runs only while something does, so nothing listens during the rest of
/// the game.
public final class MicrophoneBuffer: Sendable {
    private struct State {
        var samples: [Int16] = []
        var isRunning = false
        var lastRead = 0.0
        /// When the microphone was started, or last heard something.
        var lastSign = 0.0
    }

    /// Longer than this, and what is said would come late.
    private static let longest = 0.1
    private static let patience = 2.0

    public let sampleRate: Int
    private let now: @Sendable () -> TimeInterval
    private let start: @Sendable () -> Void
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// - Parameter start: starts the microphone, also one that fell silent.
    ///   Must not wait for it.
    public init(sampleRate: Int, now: @escaping @Sendable () -> TimeInterval, start: @escaping @Sendable () -> Void) {
        self.sampleRate = sampleRate
        self.now = now
        self.start = start
    }

    public func read(into samples: UnsafeMutableBufferPointer<Int16>) -> Int {
        let now = now()
        let (count, needsStart) = state.withLockUnchecked { state in
            state.lastRead = now
            let needsStart = !state.isRunning || now - state.lastSign > Self.patience
            if needsStart {
                state.isRunning = true
                state.lastSign = now
            }
            let count = min(samples.count, state.samples.count)
            for index in 0 ..< count { samples[index] = state.samples[index] }
            state.samples.removeFirst(count)
            return (count, needsStart)
        }
        if needsStart { start() }
        return count
    }

    /// Returns false when nothing has read for a while: the microphone
    /// should stop then.
    public func append(_ heard: [Int16]) -> Bool {
        let now = now(), most = Int(Double(sampleRate) * Self.longest)
        return state.withLock { state in
            guard state.isRunning, now - state.lastRead <= Self.patience else {
                state = State()
                return false
            }
            state.lastSign = now
            state.samples += heard
            if state.samples.count > most { state.samples.removeFirst(state.samples.count - most) }
            return true
        }
    }
}

/// The microphone as the core sees it. Its address is the core's handle.
final class CoreMicrophone: Sendable {
    private let source: MicrophoneReading
    private let isOn = OSAllocatedUnfairLock(initialState: false)

    init(source: MicrophoneReading) { self.source = source }

    var isActive: Bool {
        get { isOn.withLock { $0 } }
        set { isOn.withLock { $0 = newValue } }
    }

    var sampleRate: Int { source.sampleRate }

    /// Nil while it is off.
    func read(into samples: UnsafeMutableBufferPointer<Int16>) -> Int? {
        isActive ? source.read(into: samples) : nil
    }

    var handle: OpaquePointer { OpaquePointer(Unmanaged.passUnretained(self).toOpaque()) }

    static func at(_ handle: OpaquePointer?) -> CoreMicrophone? {
        handle.map { Unmanaged<CoreMicrophone>.fromOpaque(UnsafeRawPointer($0)).takeUnretainedValue() }
    }

    /// Everything but `open_mic`, which is not told about any microphone.
    static func interface(open: @escaping retro_open_mic_t) -> retro_microphone_interface {
        retro_microphone_interface(
            interface_version: UInt32(RETRO_MICROPHONE_INTERFACE_VERSION),
            open_mic: open,
            close_mic: { CoreMicrophone.at($0)?.isActive = false },
            get_params: { handle, parameters in
                guard let microphone = CoreMicrophone.at(handle), let parameters else { return false }
                parameters.pointee.rate = UInt32(microphone.sampleRate)
                return true
            },
            set_mic_state: { handle, isOn in
                guard let microphone = CoreMicrophone.at(handle) else { return false }
                microphone.isActive = isOn
                return true
            },
            get_mic_state: { CoreMicrophone.at($0)?.isActive ?? false },
            read_mic: { handle, samples, count in
                guard let samples else { return -1 }
                return CoreMicrophone.at(handle)?.read(into: UnsafeMutableBufferPointer(start: samples, count: count))
                    .map(Int32.init) ?? -1
            }
        )
    }
}
