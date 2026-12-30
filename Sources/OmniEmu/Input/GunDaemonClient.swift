import Foundation
import SystemExtensions

/// Where the OmniEmuGunHID system extension activation stands.
enum GunDriverState: Equatable, Sendable {
    /// No activation request has been submitted.
    case notRequested
    /// Submitted; macOS has not answered yet.
    case activating
    /// macOS is waiting for the user to allow the extension in System
    /// Settings. The pending request finishes on its own once allowed.
    case needsApproval
    /// Active and enabled.
    case activated
    /// Allowed, but macOS finishes the install after a restart.
    case needsRestart
    /// The request failed; the description is the system error.
    case failed(String)
}

/// Activates the gun driver extension and reports how the request goes,
/// so a setup screen can follow it without knowing about SystemExtensions.
@MainActor
protocol GunDriverActivating: AnyObject {
    var state: GunDriverState { get }
    /// Told on every state change.
    var onStateChange: ((GunDriverState) -> Void)? { get set }
    /// Submits the activation request (a no-op once approved).
    func start()
}

/// Owns the OmniEmuGunHID system extension activation. The extension
/// claims the RetroShooter guns directly as USB HID devices and
/// publishes virtual absolute mice and joysticks in their place; no
/// helper process is involved. The request is idempotent once approved.
@MainActor
final class GunDaemonClient: NSObject, GunDriverActivating {
    /// Differs between builds, as each developer team needs ids of its own.
    static let dextIdentifierKey = "OmniEmuGunDriverIdentifier"

    private let dextIdentifier: String

    init(dextIdentifier: String) {
        self.dextIdentifier = dextIdentifier
    }

    /// The driver that comes with the app in `bundle`.
    convenience init(bundle: Bundle) {
        self.init(dextIdentifier: bundle.object(forInfoDictionaryKey: Self.dextIdentifierKey) as? String ?? "")
    }

    private(set) var state: GunDriverState = .notRequested {
        didSet {
            guard state != oldValue else { return }
            onStateChange?(state)
        }
    }
    var onStateChange: ((GunDriverState) -> Void)?

    func start() {
        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: dextIdentifier,
            queue: .main
        )
        request.delegate = self
        state = .activating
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
        NSLog("OmniEmu: OmniEmuGunHID system extension needs user approval (System Settings → Login Items & Extensions → Driver Extensions)")
        state = .needsApproval
    }

    func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        NSLog("OmniEmu: OmniEmuGunHID system extension request finished: %@", String(describing: result))
        state = result == .willCompleteAfterReboot ? .needsRestart : .activated
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        NSLog("OmniEmu: OmniEmuGunHID system extension request failed: %@", error.localizedDescription)
        state = .failed(error.localizedDescription)
    }
}
