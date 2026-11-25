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
    private let pinCursorButton = NSButton()
    private let gunDaemonButton = NSButton()
    private let cabinetScreenField = NSTextField()
    private let calibrateGunsButton = NSButton()
    private let calibrateMAMEAimButton = NSButton()
    private let gunP1MouseField = NSTextField()
    private let gunP2MouseField = NSTextField()
    private let fightP1JoyField = NSTextField()
    private let fightP2JoyField = NSTextField()
    private let gamepadP1JoyField = NSTextField()
    private let gamepadP2JoyField = NSTextField()
    private let detectDevicesButton = NSButton()
    private let deviceStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// Called with the cabinet screen index when the user asks to calibrate
    /// the guns; the window controller spawns the helper process.
    var onCalibrateGuns: ((Int) -> Void)?
    /// Opens Mamer's own aim-calibration overlay (samples the gun positions
    /// at the screen edges and stores the bounds MAME maps to the screen).
    var onCalibrateMAMEAim: (() -> Void)?
    /// Runs a short MAME probe and reports the device listing MAME sees.
    /// The window controller parses it, prefills the device fields and
    /// shows the result in the status label.
    var onDetectDevices: ((@escaping (Result<[MAMEInputListParser.Device], Error>) -> Void) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]
        PrefsLayout.configureField(recoilHostField, placeholder: "127.0.0.1", delegate: self)
        PrefsLayout.configureField(recoilPortField, placeholder: "8000", delegate: self)
        PrefsLayout.configureField(sindenThicknessField, placeholder: "0.02", delegate: self)
        PrefsLayout.configureField(cabinetScreenField, placeholder: "0", delegate: self)
        PrefsLayout.configureField(gunP1MouseField, placeholder: "1", delegate: self)
        PrefsLayout.configureField(gunP2MouseField, placeholder: "2", delegate: self)
        PrefsLayout.configureField(fightP1JoyField, placeholder: "1", delegate: self)
        PrefsLayout.configureField(fightP2JoyField, placeholder: "2", delegate: self)
        PrefsLayout.configureField(gamepadP1JoyField, placeholder: "1", delegate: self)
        PrefsLayout.configureField(gamepadP2JoyField, placeholder: "2", delegate: self)
        configureCheckbox(recoilEnabledButton, title: "Enable recoil feedback")
        configureCheckbox(sindenEnabledButton, title: "Enable Sinden border")
        configureCheckbox(downloadArtworkButton, title: "Download missing artwork")
        configureCheckbox(pinCursorButton, title: "Pin system cursor when guns move")
        configureCheckbox(gunDaemonButton, title: "Gun daemon (virtual HID devices)")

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

        calibrateMAMEAimButton.title = "Calibrate MAME aim…"
        calibrateMAMEAimButton.bezelStyle = .rounded
        calibrateMAMEAimButton.target = self
        calibrateMAMEAimButton.action = #selector(calibrateMAMEAim(_:))
        calibrateMAMEAimButton.translatesAutoresizingMaskIntoConstraints = false

        let calibrateAimNote = NSTextField(wrappingLabelWithString: "Measures where the guns actually point at the screen edges and stores the bounds MAME maps to the screen. Needed because the gun camera sees more than a 16:9 screen: without this, aim stops short of the bottom edge.")
        calibrateAimNote.font = .systemFont(ofSize: 11)
        calibrateAimNote.textColor = .secondaryLabelColor
        calibrateAimNote.translatesAutoresizingMaskIntoConstraints = false

        let gunMouseNote = NSTextField(wrappingLabelWithString: "MAME lightgun device number each gun uses (\"Input: Adding lightgun #N\" order; gun 1 and 2 in virtual-HID mode). Swap the two values if the players come out reversed.")
        gunMouseNote.font = .systemFont(ofSize: 11)
        gunMouseNote.textColor = .secondaryLabelColor
        gunMouseNote.translatesAutoresizingMaskIntoConstraints = false

        let joyNote = NSTextField(wrappingLabelWithString: "MAME joystick number each player uses (MAME's \"Input: Adding joystick #N\" order). Keyboard stays on every mapping, so desktop play keeps working.")
        joyNote.font = .systemFont(ofSize: 11)
        joyNote.textColor = .secondaryLabelColor
        joyNote.translatesAutoresizingMaskIntoConstraints = false

        detectDevicesButton.title = "Detect devices…"
        detectDevicesButton.bezelStyle = .rounded
        detectDevicesButton.target = self
        detectDevicesButton.action = #selector(detectDevices(_:))
        detectDevicesButton.translatesAutoresizingMaskIntoConstraints = false

        deviceStatusLabel.font = .systemFont(ofSize: 11)
        deviceStatusLabel.textColor = .secondaryLabelColor
        deviceStatusLabel.translatesAutoresizingMaskIntoConstraints = false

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
        PrefsLayout.addFullWidth(calibrateMAMEAimButton, to: stack)
        PrefsLayout.addFullWidth(calibrateAimNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 gun mouse", controls: [gunP1MouseField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 gun mouse", controls: [gunP2MouseField]), to: stack)
        PrefsLayout.addFullWidth(gunMouseNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Fight sticks"), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 joystick", controls: [fightP1JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 joystick", controls: [fightP2JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Gamepads"), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 joystick", controls: [gamepadP1JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 joystick", controls: [gamepadP2JoyField]), to: stack)
        PrefsLayout.addFullWidth(joyNote, to: stack)
        PrefsLayout.addFullWidth(detectDevicesButton, to: stack)
        PrefsLayout.addFullWidth(deviceStatusLabel, to: stack)
        PrefsLayout.addFullWidth(librarySeparator, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Library"), to: stack)
        PrefsLayout.addFullWidth(downloadArtworkButton, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Cabinet screen", controls: [cabinetScreenField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("System cursor"), to: stack)
        PrefsLayout.addFullWidth(pinCursorButton, to: stack)
        let pinCursorNote = NSTextField(wrappingLabelWithString: "Guns are absolute mice, so macOS moves the system pointer with every aim report. With this on, Mamer warps the pointer to the screen edge whenever a gun moves; the trackpad still works normally between gun reports.")
        pinCursorNote.font = .systemFont(ofSize: 11)
        pinCursorNote.textColor = .secondaryLabelColor
        pinCursorNote.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(pinCursorNote, to: stack)
        PrefsLayout.addFullWidth(gunDaemonButton, to: stack)
        let gunDaemonNote = NSTextField(wrappingLabelWithString: "The MamerGunHID system extension claims the real guns as USB HID devices and publishes virtual absolute mice and joysticks for MAME, PCSX2 and DuckStation. The real guns never touch the system pointer. Needs the system extension approved in System Settings, and a restart. Turn off to calibrate the guns.")
        gunDaemonNote.font = .systemFont(ofSize: 11)
        gunDaemonNote.textColor = .secondaryLabelColor
        gunDaemonNote.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(gunDaemonNote, to: stack)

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
        pinCursorButton.state = config.pinSystemCursor ? .on : .off
        gunDaemonButton.state = config.gunDaemonEnabled ? .on : .off
        cabinetScreenField.stringValue = String(config.cabinetScreenIndex)
        let mappings = config.mameMappings ?? MAMEMappingConfig()
        gunP1MouseField.stringValue = String(mappings.lightGun.player1Index)
        gunP2MouseField.stringValue = String(mappings.lightGun.player2Index)
        fightP1JoyField.stringValue = String(mappings.fightPad.player1Index)
        fightP2JoyField.stringValue = String(mappings.fightPad.player2Index)
        gamepadP1JoyField.stringValue = String(mappings.gamepad.player1Index)
        gamepadP2JoyField.stringValue = String(mappings.gamepad.player2Index)
        updateFeatureEnabledStates()
    }

    // MARK: - Values for config building

    var recoilEnabled: Bool { recoilEnabledButton.state == .on }
    var recoilHost: String { recoilHostField.stringValue }
    var recoilPort: String { recoilPortField.stringValue }
    var sindenEnabled: Bool { sindenEnabledButton.state == .on }
    var sindenThickness: String { sindenThicknessField.stringValue }
    var downloadArtwork: Bool { downloadArtworkButton.state == .on }
    var pinSystemCursor: Bool { pinCursorButton.state == .on }
    var gunDaemonEnabled: Bool { gunDaemonButton.state == .on }
    var cabinetScreen: String { cabinetScreenField.stringValue }
    var gunP1Mouse: String { gunP1MouseField.stringValue }
    var gunP2Mouse: String { gunP2MouseField.stringValue }
    var fightP1Joy: String { fightP1JoyField.stringValue }
    var fightP2Joy: String { fightP2JoyField.stringValue }
    var gamepadP1Joy: String { gamepadP1JoyField.stringValue }
    var gamepadP2Joy: String { gamepadP2JoyField.stringValue }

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

    @objc private func calibrateMAMEAim(_ sender: NSButton) {
        onCalibrateMAMEAim?()
    }

    @objc private func detectDevices(_ sender: NSButton) {
        guard let onDetectDevices else { return }
        detectDevicesButton.isEnabled = false
        deviceStatusLabel.stringValue = "Probing MAME device list…"
        onDetectDevices { [weak self] result in
            // Delivered on the main actor by the window controller.
            guard let self else { return }
            self.detectDevicesButton.isEnabled = true
            switch result {
            case .success(let devices):
                self.applyDetection(devices)
            case .failure(let error):
                self.deviceStatusLabel.stringValue = error.localizedDescription
            }
        }
    }

    /// Prefills the device fields from a probe result. In virtual-HID
    /// mode each gun is its own MAME lightgun device (GUNCODE_1 = slot 1,
    /// GUNCODE_2 = slot 2), so the lightgun list maps straight onto the
    /// gun fields. Without lightgun devices (dext off, plain SDL) the
    /// probe falls back to the last two mice. Fight sticks take the first
    /// joysticks that are not the guns' own virtual sticks, and gamepads
    /// the next pair. If players come out swapped in game, flip the two
    /// fields of that kind.
    private func applyDetection(_ devices: [MAMEInputListParser.Device]) {
        let lightguns = MAMEInputListParser.devices(devices, of: .lightgun)
            .sorted { $0.index < $1.index }
        let mice = MAMEInputListParser.devices(devices, of: .mouse)
        // The guns' virtual sticks (Mamer Gun N Stick) pollute the
        // joystick list; exclude them so fight stick detection sees only
        // real pads.
        let joysticks = MAMEInputListParser.devices(devices, of: .joystick)
            .filter { !$0.name.contains("Mamer Gun") }
        var parts: [String] = []
        if lightguns.count >= 2 {
            let p1 = lightguns[0].index
            let p2 = lightguns[1].index
            gunP1MouseField.stringValue = String(p1)
            gunP2MouseField.stringValue = String(p2)
            parts.append("\(lightguns.count) lightguns (guns set to \(p1) and \(p2))")
        } else if mice.count >= 2 {
            let p1 = mice[mice.count - 2].index
            let p2 = mice[mice.count - 1].index
            gunP1MouseField.stringValue = String(p1)
            gunP2MouseField.stringValue = String(p2)
            parts.append("\(mice.count) mice (guns set to \(p1) and \(p2))")
        } else if !lightguns.isEmpty || !mice.isEmpty {
            parts.append("gun devices missing — plug both guns in for gun detection")
        }
        if joysticks.count >= 2 {
            let f1 = joysticks[0].index
            let f2 = joysticks[1].index
            fightP1JoyField.stringValue = String(f1)
            fightP2JoyField.stringValue = String(f2)
            parts.append("\(joysticks.count) joysticks (fight sticks set to \(f1) and \(f2))")
            if joysticks.count >= 4 {
                let g1 = joysticks[2].index
                let g2 = joysticks[3].index
                gamepadP1JoyField.stringValue = String(g1)
                gamepadP2JoyField.stringValue = String(g2)
                parts[parts.count - 1] = "\(joysticks.count) joysticks (fight sticks \(f1)/\(f2), gamepads \(g1)/\(g2))"
            }
        } else if !joysticks.isEmpty {
            parts.append("\(joysticks.count) joystick device\(joysticks.count == 1 ? "" : "s") — plug both sticks in for detection")
        }
        let detail = parts.joined(separator: "; ")
        if parts.isEmpty {
            deviceStatusLabel.stringValue = "MAME saw no guns, mice or joysticks — plug the controllers in and try again."
        } else {
            deviceStatusLabel.stringValue = "MAME saw \(detail). Swap two fields of one kind if its players come out reversed."
        }
        delegate?.featuresTabMarkDirty()
    }
}

extension FeaturesTabView: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        guard notification.object as? NSTextField != nil else { return }
        delegate?.featuresTabMarkDirty()
    }
}
