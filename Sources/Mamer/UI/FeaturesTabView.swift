import AppKit

/// The window controller's concern the Features tab delegates upward.
@MainActor
protocol FeaturesTabViewDelegate: AnyObject {
    func featuresTabMarkDirty()
}

/// Features tab: recoil, Sinden border, artwork downloads and the cabinet
/// screen index. Owns its controls; the window controller reads the values
/// back when building the saved config.
@MainActor
final class FeaturesTabView: NSView {
    weak var delegate: FeaturesTabViewDelegate?

    private let recoilEnabledButton = NSButton()
    private let recoilHostField = NSTextField()
    private let recoilPortField = NSTextField()
    private let sindenEnabledButton = NSButton()
    private let sindenThicknessField = NSTextField()
    private let downloadArtworkButton = NSButton()
    private let cabinetScreenField = NSTextField()
    private let calibrateGunsButton = NSButton()
    /// Called with the cabinet screen index when the user asks to calibrate
    /// the guns; the window controller spawns the helper process.
    var onCalibrateGuns: ((Int) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        PrefsLayout.configureField(recoilHostField, placeholder: "127.0.0.1", delegate: self)
        PrefsLayout.configureField(recoilPortField, placeholder: "8000", delegate: self)
        PrefsLayout.configureField(sindenThicknessField, placeholder: "0.02", delegate: self)
        PrefsLayout.configureField(cabinetScreenField, placeholder: "0", delegate: self)
        configureCheckbox(recoilEnabledButton, title: "Enable recoil feedback")
        configureCheckbox(sindenEnabledButton, title: "Enable Sinden border")
        configureCheckbox(downloadArtworkButton, title: "Download missing artwork")

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let recoilNote = NSTextField(wrappingLabelWithString: "Connects to MAME's network output server and arms light guns during a game session.")
        recoilNote.font = .systemFont(ofSize: 11)
        recoilNote.textColor = .secondaryLabelColor
        recoilNote.translatesAutoresizingMaskIntoConstraints = false

        let sindenNote = NSTextField(wrappingLabelWithString: "Sinden mode: shows a white tracking border over light-gun games. Thickness is a fraction of the screen height (0.01–0.05 sensible).")
        sindenNote.font = .systemFont(ofSize: 11)
        sindenNote.textColor = .secondaryLabelColor
        sindenNote.translatesAutoresizingMaskIntoConstraints = false

        calibrateGunsButton.title = "Calibrate light guns…"
        calibrateGunsButton.bezelStyle = .rounded
        calibrateGunsButton.target = self
        calibrateGunsButton.action = #selector(calibrateGuns(_:))
        calibrateGunsButton.translatesAutoresizingMaskIntoConstraints = false

        let calibrateNote = NSTextField(wrappingLabelWithString: "Opens the fullscreen Retro Shooter crosshair-setting screen on the cabinet display: press START on a gun, then shoot the four bullseyes. Esc returns.")
        calibrateNote.font = .systemFont(ofSize: 11)
        calibrateNote.textColor = .secondaryLabelColor
        calibrateNote.translatesAutoresizingMaskIntoConstraints = false

        let recoilSeparator = NSBox()
        recoilSeparator.boxType = .separator
        recoilSeparator.translatesAutoresizingMaskIntoConstraints = false

        let librarySeparator = NSBox()
        librarySeparator.boxType = .separator
        librarySeparator.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Recoil feedback"), to: stack)
        PrefsLayout.addFullWidth(recoilEnabledButton, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Host", controls: [recoilHostField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Port", controls: [recoilPortField]), to: stack)
        PrefsLayout.addFullWidth(recoilNote, to: stack)
        PrefsLayout.addFullWidth(recoilSeparator, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Sinden border"), to: stack)
        PrefsLayout.addFullWidth(sindenEnabledButton, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Thickness", controls: [sindenThicknessField]), to: stack)
        PrefsLayout.addFullWidth(sindenNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Light guns"), to: stack)
        PrefsLayout.addFullWidth(calibrateGunsButton, to: stack)
        PrefsLayout.addFullWidth(calibrateNote, to: stack)
        PrefsLayout.addFullWidth(librarySeparator, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Library"), to: stack)
        PrefsLayout.addFullWidth(downloadArtworkButton, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Cabinet screen", controls: [cabinetScreenField]), to: stack)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])
        updateFeatureEnabledStates()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func configureCheckbox(_ button: NSButton, title: String) {
        button.setButtonType(.switch)
        button.title = title
        button.alignment = .left
        button.target = self
        button.action = #selector(featureToggled(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    // MARK: - Loading

    func load(config: AppConfig) {
        let recoil = config.recoil ?? RecoilConfig(enabled: false)
        recoilEnabledButton.state = recoil.enabled ? .on : .off
        recoilHostField.stringValue = recoil.host
        recoilPortField.stringValue = String(recoil.port)

        let sinden = config.sindenBorder ?? SindenBorderConfig(enabled: false)
        sindenEnabledButton.state = sinden.enabled ? .on : .off
        sindenThicknessField.stringValue = String(sinden.borderThickness)

        downloadArtworkButton.state = config.downloadArtwork ? .on : .off
        cabinetScreenField.stringValue = String(config.cabinetScreenIndex)
        updateFeatureEnabledStates()
    }

    // MARK: - Values for config building

    var recoilEnabled: Bool { recoilEnabledButton.state == .on }
    var recoilHost: String { recoilHostField.stringValue }
    var recoilPort: String { recoilPortField.stringValue }
    var sindenEnabled: Bool { sindenEnabledButton.state == .on }
    var sindenThickness: String { sindenThicknessField.stringValue }
    var downloadArtwork: Bool { downloadArtworkButton.state == .on }
    var cabinetScreen: String { cabinetScreenField.stringValue }

    private func updateFeatureEnabledStates() {
        let recoilOn = recoilEnabledButton.state == .on
        recoilHostField.isEnabled = recoilOn
        recoilPortField.isEnabled = recoilOn
        let sindenOn = sindenEnabledButton.state == .on
        sindenThicknessField.isEnabled = sindenOn
    }

    @objc private func featureToggled(_ sender: NSButton) {
        updateFeatureEnabledStates()
        delegate?.featuresTabMarkDirty()
    }

    @objc private func calibrateGuns(_ sender: NSButton) {
        let screenIndex = Int(cabinetScreenField.stringValue) ?? 0
        onCalibrateGuns?(screenIndex)
    }
}

extension FeaturesTabView: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField != nil else { return }
        delegate?.featuresTabMarkDirty()
    }
}
