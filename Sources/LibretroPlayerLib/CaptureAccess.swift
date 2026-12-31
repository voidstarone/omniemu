import AVFoundation
import Foundation
import PlayerControl

/// Has macOS ask the user, the first time a game uses the microphone or the
/// camera. Belongs to its queue.
final class CaptureAccess: @unchecked Sendable {
    private let kind: CaptureKind
    private let authorizer: CaptureAuthorizing
    private let queue: DispatchQueue
    private var isAsking = false

    init(kind: CaptureKind, authorizer: CaptureAuthorizing, queue: DispatchQueue) {
        self.kind = kind
        self.authorizer = authorizer
        self.queue = queue
    }

    /// Calls `action` on the queue once the user allows it; not at all if
    /// they refuse.
    func use(_ action: @escaping @Sendable () -> Void) {
        switch authorizer.status(kind) {
        case .authorized: action()
        case .notDetermined where !isAsking:
            isAsking = true
            authorizer.requestAccess(kind) { [self] isAllowed in
                queue.async { [self] in
                    isAsking = false
                    if isAllowed { action() }
                }
            }
        default: break
        }
    }
}
