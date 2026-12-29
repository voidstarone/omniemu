import Foundation

/// What Settings and the setup assistant say about an emulator OmniEmu can set
/// up itself. AppKit-free, so the wording is unit tested without a window.
struct EmulatorInstallOffer: Equatable {
    let text: String
    /// Title of the button that starts it; nil when there is nothing to do.
    var button: String?
    var isBusy = false

    /// - Parameter isInUse: OmniEmu runs this very copy already.
    init(release: EmulatorRelease, state: EmulatorInstallState, isInUse: Bool) {
        let limitation = release.limitation.map { "\n\($0)" } ?? ""
        switch state {
        case .missing:
            let size = ByteCountFormatter.string(fromByteCount: release.downloadSize, countStyle: .file)
            text = String(localized: "OmniEmu can download \(release.name) (\(size)) and set it up for itself.\(limitation)")
            button = String(localized: "Set Up \(release.name)")
        case .installing(let step):
            text = step
            isBusy = true
        case .failed(let reason):
            text = String(localized: "\(release.name) could not be set up: \(reason)")
            button = String(localized: "Try Again")
        case .installed where isInUse:
            text = String(localized: "This is OmniEmu's own \(release.name).\(limitation)")
        case .installed:
            text = String(localized: "OmniEmu has its own \(release.name), which is not in use.\(limitation)")
            button = String(localized: "Use OmniEmu's Own")
        }
    }

    @MainActor
    init(_ installer: EmulatorInstaller, executableInUse: String?) {
        self.init(release: installer.release, state: installer.state, isInUse: executableInUse == installer.executable)
    }
}
