import AppKit

/// The window controller's concern the Features tab delegates upward.
@MainActor
protocol FeaturesTabViewDelegate: AnyObject {
    func featuresTabChanged()
    /// A calibration could not start because a field it needs is invalid.
    func featuresTabRejectedCalibration(message: String)
}

/// Features tab: recoil, Sinden border, arcade
/// coins, artwork downloads and the full-screen display.
/// Owns its controls; the window controller reads the values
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
    private let gunCursorButton = NSButton()
    private let cabinetScreenField = NSTextField()
    private let calibrateGunsButton = NSButton()
    private let calibrateMAMEAimButton = NSButton()
    private let fightP1JoyField = NSTextField()
    private let fightP2JoyField = NSTextField()
    private let gamepadP1JoyField = NSTextField()
    private let gamepadP2JoyField = NSTextField()
    private let coinPriceField = NSTextField()
    private let coinCurrencyPopUp = NSPopUpButton()
    private let coinPricing: CoinPricing
    private let coinsLabel = NSTextField(labelWithString: "")
    private let coins: ArcadeCoinReading
    private let mamePortEditor = MAMEPortOverridesEditorView()
    /// What is shown only while light guns are offered.
    private var lightGunRows: [NSView] = []
    var offersLightGuns = false {
        didSet { showOfferedRows() }
    }
    /// What is shown only while Sinden guns are offered as well.
    private var sindenRows: [NSView] = []
    var offersSinden = false {
        didSet { showOfferedRows() }
    }
    /// Called with the cabinet screen index when the user asks to calibrate
    /// the guns; the window controller spawns the helper process.
    var onCalibrateGuns: ((Int) -> Void)?
    /// Opens OmniEmu's own aim-calibration overlay (samples the gun positions
    /// at the screen edges and stores the bounds MAME maps to the screen).
    var onCalibrateMAMEAim: (() -> Void)?

    init(coinPricing: CoinPricing, coins: ArcadeCoinReading) {
        self.coinPricing = coinPricing
        self.coins = coins
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        PrefsLayout.configureField(recoilHostField, placeholder: "127.0.0.1", delegate: self)
        PrefsLayout.configureField(recoilPortField, placeholder: "8000", delegate: self)
        PrefsLayout.configureField(sindenThicknessField, placeholder: "0.02", delegate: self)
        PrefsLayout.configureField(cabinetScreenField, placeholder: "0", delegate: self)
        PrefsLayout.configureField(fightP1JoyField, placeholder: "1", delegate: self)
        PrefsLayout.configureField(fightP2JoyField, placeholder: "2", delegate: self)
        PrefsLayout.configureField(gamepadP1JoyField, placeholder: "1", delegate: self)
        PrefsLayout.configureField(gamepadP2JoyField, placeholder: "2", delegate: self)
        PrefsLayout.configureField(coinPriceField, delegate: self)
        coinPriceField.setAccessibilityLabel(String(localized: "Price of a coin"))
        configureCurrencies()
        configureCheckbox(recoilEnabledButton, title: String(localized: "Enable recoil feedback"))
        configureCheckbox(sindenEnabledButton, title: String(localized: "Enable Sinden border"))
        configureCheckbox(downloadArtworkButton, title: String(localized: "Also download missing artwork and metadata for older games"))
        downloadArtworkButton.toolTip = String(localized: "New games are always matched and get their artwork when a scan finds them. This asks again about the others after every scan.")
        configureCheckbox(pinCursorButton, title: String(localized: "Pin system cursor when guns move"))
        configureCheckbox(gunDaemonButton, title: String(localized: "Gun daemon (virtual HID devices)"))
        configureCheckbox(gunCursorButton, title: String(localized: "Gun controls system cursor"))

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        let recoilNote = NSTextField(wrappingLabelWithString: String(localized: "Connects to MAME's network output server and arms light guns during a game session."))
        recoilNote.font = .systemFont(ofSize: 11)
        recoilNote.textColor = .secondaryLabelColor
        recoilNote.translatesAutoresizingMaskIntoConstraints = false

        let sindenNote = NSTextField(wrappingLabelWithString: String(localized: "Sinden mode: shows a white tracking border over light-gun games. Thickness is a fraction of the screen height (0.01–0.05 sensible)."))
        sindenNote.font = .systemFont(ofSize: 11)
        sindenNote.textColor = .secondaryLabelColor
        sindenNote.translatesAutoresizingMaskIntoConstraints = false

        calibrateGunsButton.title = String(localized: "Calibrate RetroShooter guns…")
        calibrateGunsButton.bezelStyle = .rounded
        calibrateGunsButton.target = self
        calibrateGunsButton.action = #selector(calibrateGuns(_:))
        calibrateGunsButton.translatesAutoresizingMaskIntoConstraints = false

        let calibrateNote = NSTextField(wrappingLabelWithString: String(localized: "On-gun calibration for RetroShooter guns (Retro Shooter pistol, MX24, RS3 Reaper) — other gun models need their own calibration. Opens the fullscreen crosshair-setting screen on the full-screen display: shoot the four bullseyes with one gun; the gun stores the result itself and every emulator uses it. Replaces the calibration stored on the gun. Esc cancels without saving."))
        calibrateNote.font = .systemFont(ofSize: 11)
        calibrateNote.textColor = .secondaryLabelColor
        calibrateNote.translatesAutoresizingMaskIntoConstraints = false

        calibrateMAMEAimButton.title = String(localized: "Fine-tune aim…")
        calibrateMAMEAimButton.bezelStyle = .rounded
        calibrateMAMEAimButton.target = self
        calibrateMAMEAimButton.action = #selector(calibrateMAMEAim(_:))
        calibrateMAMEAimButton.translatesAutoresizingMaskIntoConstraints = false

        let calibrateAimNote = NSTextField(wrappingLabelWithString: String(localized: "Each player shoots five targets; OmniEmu measures where the shots land and corrects the rest per gun, in MAME and in emulators that use the gun driver (PCSX2, DuckStation). Runs automatically after on-gun calibration."))
        calibrateAimNote.font = .systemFont(ofSize: 11)
        calibrateAimNote.textColor = .secondaryLabelColor
        calibrateAimNote.translatesAutoresizingMaskIntoConstraints = false

        let joyNote = NSTextField(wrappingLabelWithString: String(localized: "MAME joystick number each player uses (MAME's \"Input: Adding joystick #N\" order). Keyboard stays on every mapping, so desktop play keeps working."))
        joyNote.font = .systemFont(ofSize: 11)
        joyNote.textColor = .secondaryLabelColor
        joyNote.translatesAutoresizingMaskIntoConstraints = false

        let portNote = NSTextField(wrappingLabelWithString: String(localized: "Set the input sequence MAME reads for any port in every game, for example P1_BUTTON1 = KEYCODE_A OR JOYCODE_1_BUTTON1. A port listed here replaces what the Controls tab sets for it; NONE unbinds it. Get Info has the same for one game."))
        portNote.font = .systemFont(ofSize: 11)
        portNote.textColor = .secondaryLabelColor
        portNote.translatesAutoresizingMaskIntoConstraints = false
        mamePortEditor.onEdit = { [weak self] in self?.delegate?.featuresTabChanged() }

        let recoilSeparator = NSBox()
        recoilSeparator.boxType = .separator
        recoilSeparator.translatesAutoresizingMaskIntoConstraints = false

        let librarySeparator = NSBox()
        librarySeparator.boxType = .separator
        librarySeparator.translatesAutoresizingMaskIntoConstraints = false

        addLightGunRow(PrefsLayout.sectionLabel(String(localized: "Recoil feedback")), to: stack)
        addLightGunRow(recoilEnabledButton, to: stack)
        addLightGunRow(PrefsLayout.labeledRow(String(localized: "Host"), controls: [recoilHostField]), to: stack)
        addLightGunRow(PrefsLayout.labeledRow(String(localized: "Port"), controls: [recoilPortField]), to: stack)
        addLightGunRow(recoilNote, to: stack)
        addLightGunRow(recoilSeparator, to: stack)
        addSindenRow(PrefsLayout.sectionLabel(String(localized: "Sinden border")), to: stack)
        addSindenRow(sindenEnabledButton, to: stack)
        addSindenRow(PrefsLayout.labeledRow(String(localized: "Thickness"), controls: [sindenThicknessField]), to: stack)
        addSindenRow(sindenNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Arcade")), to: stack)
        PrefsLayout.addFullWidth(
            PrefsLayout.labeledRow(String(localized: "Price of a coin"), controls: [coinPriceField, coinCurrencyPopUp]), to: stack
        )
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(String(localized: "The coin slots of arcade cabinets show this price.")), to: stack)
        PrefsLayout.addFullWidth(coinsLabel, to: stack)
        addLightGunRow(PrefsLayout.sectionLabel(String(localized: "Light gun calibration")), to: stack)
        addLightGunRow(calibrateGunsButton, to: stack)
        addLightGunRow(calibrateNote, to: stack)
        addLightGunRow(calibrateMAMEAimButton, to: stack)
        addLightGunRow(calibrateAimNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Fight sticks")), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Player 1 joystick"), controls: [fightP1JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Player 2 joystick"), controls: [fightP2JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Gamepads")), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Player 1 joystick"), controls: [gamepadP1JoyField]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Player 2 joystick"), controls: [gamepadP2JoyField]), to: stack)
        PrefsLayout.addFullWidth(joyNote, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "MAME port overrides")), to: stack)
        PrefsLayout.addFullWidth(portNote, to: stack)
        PrefsLayout.addFullWidth(mamePortEditor, to: stack)
        PrefsLayout.addFullWidth(librarySeparator, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Library")), to: stack)
        PrefsLayout.addFullWidth(downloadArtworkButton, to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow(String(localized: "Full-screen display"), controls: [cabinetScreenField]), to: stack)
        addLightGunRow(PrefsLayout.sectionLabel(String(localized: "System cursor")), to: stack)
        addLightGunRow(pinCursorButton, to: stack)
        let pinCursorNote = NSTextField(wrappingLabelWithString: String(localized: "Guns are absolute mice, so macOS moves the system pointer with every aim report. With this on, OmniEmu warps the pointer to the screen edge whenever a gun moves; the trackpad still works normally between gun reports."))
        pinCursorNote.font = .systemFont(ofSize: 11)
        pinCursorNote.textColor = .secondaryLabelColor
        pinCursorNote.translatesAutoresizingMaskIntoConstraints = false
        addLightGunRow(pinCursorNote, to: stack)
        addLightGunRow(gunDaemonButton, to: stack)
        let gunDaemonNote = NSTextField(wrappingLabelWithString: String(localized: "The OmniEmuGunHID system extension claims the real guns as USB HID devices and publishes virtual absolute mice and joysticks for MAME, PCSX2 and DuckStation. The real guns never touch the system pointer. Needs the system extension approved in System Settings. Turn off to calibrate the guns."))
        gunDaemonNote.font = .systemFont(ofSize: 11)
        gunDaemonNote.textColor = .secondaryLabelColor
        gunDaemonNote.translatesAutoresizingMaskIntoConstraints = false
        addLightGunRow(gunDaemonNote, to: stack)
        addLightGunRow(gunCursorButton, to: stack)
        let gunCursorNote = NSTextField(wrappingLabelWithString: String(localized: "Explicit opt-in: lets the gunwarp tool warp the system cursor to the gun's aim. The watchdog daemon kills the tool the moment a gun is unplugged or this is off, so it can never pin the cursor. Needs Gun daemon above."))
        gunCursorNote.font = .systemFont(ofSize: 11)
        gunCursorNote.textColor = .secondaryLabelColor
        gunCursorNote.translatesAutoresizingMaskIntoConstraints = false
        addLightGunRow(gunCursorNote, to: stack)

        showOfferedRows()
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

    private func addLightGunRow(_ view: NSView, to stack: NSStackView) {
        PrefsLayout.addFullWidth(view, to: stack)
        lightGunRows.append(view)
    }

    private func addSindenRow(_ view: NSView, to stack: NSStackView) {
        PrefsLayout.addFullWidth(view, to: stack)
        sindenRows.append(view)
    }

    private func showOfferedRows() {
        lightGunRows.forEach { $0.isHidden = !offersLightGuns }
        sindenRows.forEach { $0.isHidden = !(offersLightGuns && offersSinden) }
    }

    private func configureCheckbox(_ button: NSButton, title: String) {
        button.setButtonType(.switch)
        button.title = title
        button.alignment = .left
        button.target = self
        button.action = #selector(featureToggled(_:))
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    /// The Mac's currency first, then the others by name.
    private func configureCurrencies() {
        let choices: [(String, String?)] = [(String(localized: "Same as this Mac (\(coinPricing.macCurrency))"), nil)]
            + coinPricing.currencies.map { ("\($0.name) (\($0.code))", $0.code) }
        for (title, code) in choices {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = code
            coinCurrencyPopUp.menu?.addItem(item)
        }
        coinCurrencyPopUp.menu?.insertItem(.separator(), at: 1)
        coinCurrencyPopUp.target = self
        coinCurrencyPopUp.action = #selector(currencyChanged(_:))
        coinCurrencyPopUp.setAccessibilityLabel(String(localized: "Currency"))
    }

    private var coinCurrency: String? { coinCurrencyPopUp.selectedItem?.representedObject as? String }

    /// An empty field stands for a usual coin of the currency.
    private func showUsualCoin() {
        coinPriceField.placeholderString = coinPricing.input(coinPricing.price(for: CoinPriceChoice(currency: coinCurrency)).amount)
    }

    @objc private func currencyChanged(_ sender: NSPopUpButton) {
        showUsualCoin()
        delegate?.featuresTabChanged()
    }

    // MARK: - Loading

    /// Counts what fell in since it was last shown.
    func showCoins() {
        Task { coinsLabel.stringValue = await coins.total().text }
    }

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
        gunCursorButton.state = config.gunCursorEnabled ? .on : .off
        cabinetScreenField.stringValue = String(config.cabinetScreenIndex)
        let mappings = config.mameMappings ?? MAMEMappingConfig()
        fightP1JoyField.stringValue = String(mappings.fightPad.player1Index)
        fightP2JoyField.stringValue = String(mappings.fightPad.player2Index)
        gamepadP1JoyField.stringValue = String(mappings.gamepad.player1Index)
        gamepadP2JoyField.stringValue = String(mappings.gamepad.player2Index)
        mamePortEditor.load(config.mamePortOverrides)
        coinPriceField.stringValue = config.coinPrice.amount.map(coinPricing.input) ?? ""
        let currency = coinCurrencyPopUp.itemArray.firstIndex {
            !$0.isSeparatorItem && $0.representedObject as? String == config.coinPrice.currency
        }
        coinCurrencyPopUp.selectItem(at: currency ?? 0)
        showUsualCoin()
        showCoins()
        updateFeatureEnabledStates()
    }

    // MARK: - Values for config building

    /// The tab's values as the controls hold them, unvalidated.
    var draft: FeaturesDraft {
        FeaturesDraft(
            recoilEnabled: recoilEnabledButton.state == .on,
            recoilHost: recoilHostField.stringValue,
            recoilPort: recoilPortField.stringValue,
            sindenEnabled: sindenEnabledButton.state == .on,
            sindenThickness: sindenThicknessField.stringValue,
            cabinetScreen: cabinetScreenField.stringValue,
            downloadArtwork: downloadArtworkButton.state == .on,
            pinSystemCursor: pinCursorButton.state == .on,
            gunDaemonEnabled: gunDaemonButton.state == .on,
            gunCursorEnabled: gunCursorButton.state == .on,
            mameMappings: MAMEMappingDraft(pairs: [
                .fightPad: MAMEMappingDraft.Pair(
                    player1: fightP1JoyField.stringValue,
                    player2: fightP2JoyField.stringValue
                ),
                .gamepad: MAMEMappingDraft.Pair(
                    player1: gamepadP1JoyField.stringValue,
                    player2: gamepadP2JoyField.stringValue
                ),
            ]),
            mamePorts: mamePortEditor.editedRows,
            coinPrice: coinPriceField.stringValue,
            coinCurrency: coinCurrency
        )
    }

    private func updateFeatureEnabledStates() {
        let recoilOn = recoilEnabledButton.state == .on
        recoilHostField.isEnabled = recoilOn
        recoilPortField.isEnabled = recoilOn
        let sindenOn = sindenEnabledButton.state == .on
        sindenThicknessField.isEnabled = sindenOn
        // Cursor control by the gun only makes sense through the virtual
        // devices the daemon publishes.
        gunCursorButton.isEnabled = gunDaemonButton.state == .on
    }

    @objc private func featureToggled(_ sender: NSButton) {
        updateFeatureEnabledStates()
        delegate?.featuresTabChanged()
    }

    @objc private func calibrateGuns(_ sender: NSButton) {
        // Same rule the setting itself uses: an invalid index is reported, never
        // silently replaced by screen 0.
        do {
            let screenIndex = try PreferencesModel.cabinetScreenIndex(cabinetScreenField.stringValue)
            onCalibrateGuns?(screenIndex)
        } catch {
            delegate?.featuresTabRejectedCalibration(message: error.localizedDescription)
        }
    }

    @objc private func calibrateMAMEAim(_ sender: NSButton) {
        onCalibrateMAMEAim?()
    }
}

extension FeaturesTabView: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object as? NSTextField != nil else { return }
        delegate?.featuresTabChanged()
    }
}
