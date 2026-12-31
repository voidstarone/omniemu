import AppKit
import PlayerControl

extension CaptureKind {
    var headline: String {
        switch self {
        case .microphone: String(localized: "Microphone")
        case .camera: String(localized: "Camera")
        }
    }

    fileprivate var explanation: String {
        switch self {
        case .microphone: String(localized: "Microphone games listen to")
        case .camera: String(localized: "Camera games look through")
        }
    }

    fileprivate var automaticTitle: String {
        switch self {
        case .microphone: String(localized: "System Default")
        case .camera: String(localized: "Automatic")
        }
    }

    fileprivate var nothingTitle: String {
        switch self {
        case .microphone: String(localized: "None (Blow with a Button)")
        case .camera: String(localized: "None")
        }
    }

    /// Where macOS lets OmniEmu use them.
    fileprivate var systemSettings: URL? {
        let pane = switch self {
        case .microphone: "Privacy_Microphone"
        case .camera: "Privacy_Camera"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }
}

/// The menu a microphone or camera is chosen from.
@MainActor
final class CaptureMenu: NSObject {
    private enum Item {
        case choice(CaptureChoice)
        /// Opens the settings where macOS lets OmniEmu use them.
        case allow
    }

    let popup = NSPopUpButton()
    var connected: [ConnectedCaptureDevice] = []
    var isRefused = false
    var onChoose: ((CaptureChoice) -> Void)?
    var onAllow: ((URL) -> Void)?
    private var shown: (kind: CaptureKind, choice: CaptureChoice)?

    override init() {
        super.init()
        popup.autoenablesItems = false
        popup.target = self
        popup.action = #selector(chosen(_:))
    }

    func show(_ kind: CaptureKind, choice: CaptureChoice) {
        shown = (kind, choice)
        popup.setAccessibilityLabel(kind.explanation)
        popup.toolTip = kind == .camera
            ? String(localized: "Automatic uses the TV's camera for games on a TV that has one, and the Mac's for all others.") : nil
        popup.menu?.removeAllItems()
        add(kind.automaticTitle, .choice(.automatic))
        for device in devices(for: choice) {
            let isConnected = connected.contains { $0.id == device.id }
            add(isConnected ? device.name : String(localized: "\(device.name) (not connected)"), .choice(.device(device)))
        }
        popup.menu?.addItem(.separator())
        add(kind.nothingTitle, .choice(.nothing))
        if isRefused { add(String(localized: "Allow in System Settings…"), .allow) }
    }

    /// The connected ones, plus the chosen one when it is away.
    private func devices(for choice: CaptureChoice) -> [ConnectedCaptureDevice] {
        guard case .device(let chosen) = choice, !connected.contains(where: { $0.id == chosen.id }) else { return connected }
        return connected + [chosen]
    }

    private func add(_ title: String, _ item: Item) {
        let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        entry.representedObject = item
        popup.menu?.addItem(entry)
        if case .choice(let choice) = item, choice.source == shown?.choice.source { popup.select(entry) }
    }

    @objc private func chosen(_ sender: NSPopUpButton) {
        switch sender.selectedItem?.representedObject as? Item {
        case .choice(let choice): onChoose?(choice)
        case .allow:
            if let shown {
                show(shown.kind, choice: shown.choice)
                shown.kind.systemSettings.map { onAllow?($0) }
            }
        case nil: break
        }
    }
}
