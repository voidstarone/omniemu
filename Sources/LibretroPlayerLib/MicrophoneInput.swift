import Foundation
import PlayerControl

/// Listens to one of the Mac's microphones while the game does. macOS asks
/// the user the first time; without a microphone, or without leave to use
/// it, the game hears silence.
public final class MicrophoneInput: MicrophoneReading, @unchecked Sendable {
    /// Switches a microphone on, whose samples come on the queue.
    public typealias SessionMaking = @Sendable (
        ConnectedCaptureDevice, _ rate: Int, DispatchQueue, @escaping @Sendable ([Int16]) -> Void
    ) throws -> CaptureSession

    private static let rate = 48_000

    public var sampleRate: Int { buffer.sampleRate }

    private let source: CaptureSource
    private let finder: CaptureDeviceFinding
    private let makeSession: SessionMaking
    /// Everything below belongs to it; starting and stopping take a moment.
    let queue = DispatchQueue(label: "OmniEmuPlayer.microphone")
    private let access: CaptureAccess
    private let now: @Sendable () -> TimeInterval
    private var session: CaptureSession?
    private lazy var buffer = MicrophoneBuffer(
        sampleRate: Self.rate, now: now,
        start: { [weak self, queue] in queue.async { [weak self] in self?.access.use { [weak self] in self?.listen() } } }
    )

    /// - Parameter now: seconds since any moment.
    public init(
        source: CaptureSource, finder: CaptureDeviceFinding, authorizer: CaptureAuthorizing,
        now: @escaping @Sendable () -> TimeInterval, makeSession: @escaping SessionMaking
    ) {
        self.source = source
        self.finder = finder
        self.now = now
        self.makeSession = makeSession
        access = CaptureAccess(kind: .microphone, authorizer: authorizer, queue: queue)
        // Made here, as the core may read on any thread.
        _ = buffer
    }

    public func read(into samples: UnsafeMutableBufferPointer<Int16>) -> Int { buffer.read(into: samples) }

    // MARK: - On the queue

    private func listen() {
        stop()
        guard let device = source.device(.microphone, among: finder) else { return }
        do {
            session = try makeSession(device, Self.rate, queue) { [weak self] in self?.hear($0) }
        } catch {
            NSLog("OmniEmuPlayer: cannot listen to %@: %@", device.name, error.localizedDescription)
        }
    }

    private func hear(_ samples: [Int16]) {
        if !buffer.append(samples) { stop() }
    }

    private func stop() {
        session?.stop()
        session = nil
    }
}
