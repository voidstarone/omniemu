import Foundation
import SystemExtensions

/// Owns the MamerGunHID system extension activation. The extension
/// claims the RetroShooter guns directly as USB HID devices and
/// publishes virtual absolute mice and joysticks in their place; no
/// helper process is involved. The request is idempotent once approved.
@MainActor
final class GunDaemonClient: NSObject {
    static let dextIdentifier = "com.tlee.MamerGunHID"

    /// Submits the activation request (a no-op once approved).
    func start() {
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: Self.dextIdentifier,
            queue: .main
        )
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }
}

extension GunDaemonClient: @preconcurrency OSSystemExtensionRequestDelegate {
    func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        NSLog("Mamer: MamerGunHID system extension needs user approval (System Settings → Login Items & Extensions → Driver Extensions)")
    }

    func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        NSLog("Mamer: MamerGunHID system extension request finished: %@", String(describing: result))
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        NSLog("Mamer: MamerGunHID system extension request failed: %@", error.localizedDescription)
    }
}
