import AppKit

/// Draws an `EmulatorInstallOffer` in a platform's Emulator tab.
@MainActor
final class EmulatorInstallView: NSStackView {
    var onInstall: (() -> Void)?

    let label = PrefsLayout.hintLabel("")
    let button = NSButton()
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        PrefsLayout.configureButton(button, title: "", target: self, action: #selector(clicked(_:)))
        PrefsLayout.addFullWidth(label, to: self)
        addArrangedSubview(spinner)
        addArrangedSubview(button)
        isHidden = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Nil hides the view: OmniEmu cannot set the emulator up.
    func show(_ offer: EmulatorInstallOffer?) {
        isHidden = offer == nil
        guard let offer else { return }
        label.stringValue = offer.text
        button.title = offer.button ?? ""
        button.isHidden = offer.button == nil
        spinner.isHidden = !offer.isBusy
        if offer.isBusy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
    }

    @objc private func clicked(_ sender: NSButton) {
        onInstall?()
    }
}
