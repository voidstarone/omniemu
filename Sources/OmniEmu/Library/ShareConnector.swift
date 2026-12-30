import Foundation
import NetFS

/// Connects network shares, as the Finder's Connect to Server does.
protocol ShareConnecting: Sendable {
    /// Returns once the share is connected. macOS asks for a password it
    /// does not know; throws `CancellationError` when the user declines.
    func connect(to share: URL) async throws
}

struct NetFSShareConnectorImpl: ShareConnecting {
    func connect(to share: URL) async throws {
        // Waits for the server, and perhaps for the user: on a thread of its
        // own instead of one that Swift's tasks share.
        let status: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: NetFSMountURLSync(share as CFURL, nil, nil, nil, nil, nil, nil))
            }
        }
        if let error = Self.error(for: status) { throw error }
    }

    /// NetFS answers with an errno when positive, an OSStatus when negative.
    static func error(for status: Int32) -> Error? {
        switch status {
        case 0, EEXIST: nil
        case ECANCELED, Int32(userCanceledErr): CancellationError()
        case 1...: NSError(domain: NSPOSIXErrorDomain, code: Int(status))
        default: NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
