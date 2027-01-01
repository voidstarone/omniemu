import AppKit

/// Updates tab: how much OmniEmu does about new versions by itself. A choice
/// takes effect as it is made.
@MainActor
final class UpdatesTabView: NSView {
    private let preferences: UpdatePreferences
    private let checkButton = NSButton()
    private let installButton = NSButton()
    private let hint = PrefsLayout.hintLabel("")
    /// Cabinet mode is mentioned only where there is one.
    var offersCabinetMode = false {
        didSet { showHint() }
    }

    init(preferences: UpdatePreferences) {
        self.preferences = preferences
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        configure(checkButton, title: String(localized: "Check for updates automatically"))
        configure(installButton, title: String(localized: "Download and install updates automatically"))
        let stack = PrefsLayout.column(spacing: 10)
        for view in [
            checkButton,
            installButton,
            hint,
            PrefsLayout.hintLabel(String(localized: "While OmniEmu checks for updates automatically, it also keeps the cores of the built-in player up to date.")),
        ] {
            PrefsLayout.addFullWidth(view, to: stack)
        }
        PrefsLayout.pin(stack, to: self, inset: 16)
        showHint()
        load()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// The update window has a choice of its own, so these can change
    /// elsewhere.
    func load() {
        checkButton.state = preferences.checksAutomatically ? .on : .off
        installButton.state = preferences.installsAutomatically ? .on : .off
        installButton.isEnabled = preferences.checksAutomatically
    }

    private func showHint() {
        hint.stringValue = offersCabinetMode
            ? String(localized: "A downloaded update is installed when OmniEmu quits. Updates never interrupt a game or cabinet mode.")
            : String(localized: "A downloaded update is installed when OmniEmu quits. Updates never interrupt a game.")
    }

    private func configure(_ button: NSButton, title: String) {
        button.setButtonType(.switch)
        button.title = title
        button.alignment = .left
        button.target = self
        button.action = #selector(changed(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    @objc private func changed(_ sender: NSButton) {
        if sender === checkButton {
            preferences.checksAutomatically = sender.state == .on
        } else {
            preferences.installsAutomatically = sender.state == .on
        }
        load()
    }
}
