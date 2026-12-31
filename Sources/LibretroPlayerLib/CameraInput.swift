import Foundation
import PlayerControl

/// A microphone or camera that is running.
public protocol CaptureSession: AnyObject {
    func stop()
}

/// Looks through one of the Mac's cameras while the game does. Without a
/// camera, or without leave to use it, the game sees nothing.
public final class CameraInput: CameraLooking, @unchecked Sendable {
    /// Switches a camera on, whose pictures come on the queue.
    public typealias SessionMaking = @Sendable (
        ConnectedCaptureDevice, DispatchQueue, @escaping @Sendable (CameraPicture) -> Void
    ) throws -> CaptureSession

    private let source: CaptureSource
    private let finder: CaptureDeviceFinding
    private let makeSession: SessionMaking
    private let latest = LatestPicture()
    /// Everything below belongs to it; starting and stopping take a moment.
    let queue = DispatchQueue(label: "OmniEmuPlayer.camera", qos: .userInitiated)
    private let access: CaptureAccess
    private var session: CaptureSession?
    private var isWanted = false

    public init(
        source: CaptureSource, finder: CaptureDeviceFinding, authorizer: CaptureAuthorizing, makeSession: @escaping SessionMaking
    ) {
        self.source = source
        self.finder = finder
        self.makeSession = makeSession
        access = CaptureAccess(kind: .camera, authorizer: authorizer, queue: queue)
    }

    public func start() {
        latest.open()
        queue.async { [self] in
            isWanted = true
            access.use { [weak self] in self?.look() }
        }
    }

    public func stop() {
        latest.close()
        queue.async { [self] in
            isWanted = false
            session?.stop()
            session = nil
        }
    }

    public func takePicture() -> CameraPicture? { latest.take() }

    private func look() {
        // The game may have stopped looking while the user was asked.
        guard isWanted, session == nil, let device = source.device(.camera, among: finder) else { return }
        do {
            session = try makeSession(device, queue) { [latest] in latest.put($0) }
        } catch {
            NSLog("OmniEmuPlayer: cannot look through %@: %@", device.name, error.localizedDescription)
        }
    }
}
