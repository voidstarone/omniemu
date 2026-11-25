import AppKit

/// The window controller's concern the Controllers tab delegates upward.
@MainActor
protocol ControllersTabViewDelegate: AnyObject {
    func controllersTabMarkDirty()
}

/// Controllers tab: MAME controller mapping, starting with light guns.
/// Assigns each player slot to a MAME lightgun device (GUNCODE_<n>),
/// identifies the guns attached to the machine by model and PID, and
/// shows the RS3 Reaper control layout with its default inputs.
///
/// Fight sticks and gamepads keep their mapping fields in the Features
/// tab until this tab grows those sections; the persisted config shape
/// (MAMEMappingConfig) already covers all three kinds.
@MainActor
final class ControllersTabView: NSView {
    weak var delegate: ControllersTabViewDelegate?

    private let gunP1Popup = NSPopUpButton()
    private let gunP2Popup = NSPopUpButton()
    private let detectDevicesButton = NSButton()
    private let deviceStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// Rows describing the guns found by the last scan; rebuilt per scan.
    private let gunsStack = NSStackView()
    private let reaperToggleButton = NSButton()
    private let reaperBox = NSStackView()
    /// True while the MamerGunHID system extension claims the real guns,
    /// which changes what the scan reports and how rows are annotated.
    private var dextActive = false

    /// Number of MAME lightgun device entries shown in each player popup.
    private static let popupRange = 1...6

    /// Runs the MAME input probe and reports the device listing MAME sees.
    /// The window controller parses it and prefills the popups.
    var onDetectDevices: ((@escaping (Result<[MAMEInputListParser.Device], Error>) -> Void) -> Void)?
    /// Scans the USB HID bus for physical guns and virtual devices. The
    /// window controller supplies the persisted player classifications.
    var onScanGuns: ((@escaping ([DetectedGun]) -> Void) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        autoresizingMask = [.width, .height]

        for (popup, _) in [(gunP1Popup, 1), (gunP2Popup, 2)] {
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.target = self
            popup.action = #selector(gunPopupChanged(_:))
        }
        for index in Self.popupRange {
            gunP1Popup.addItem(withTitle: "Lightgun \(index) (GUNCODE_\(index))")
            gunP2Popup.addItem(withTitle: "Lightgun \(index) (GUNCODE_\(index))")
        }

        let mappingNote = NSTextField(wrappingLabelWithString: "Which MAME lightgun device each player slot uses. GUNCODE_1 is the first lightgun MAME sees (in virtual-HID mode, slot 1 = GUNCODE_1 and slot 2 = GUNCODE_2, deterministic). Swap the two values if the players come out reversed in game.")
        mappingNote.font = .systemFont(ofSize: 11)
        mappingNote.textColor = .secondaryLabelColor
        mappingNote.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.configureButton(detectDevicesButton, title: "Detect devices…", target: self, action: #selector(detectDevices(_:)))
        deviceStatusLabel.font = .systemFont(ofSize: 11)
        deviceStatusLabel.textColor = .secondaryLabelColor
        deviceStatusLabel.translatesAutoresizingMaskIntoConstraints = false

        gunsStack.orientation = .vertical
        gunsStack.alignment = .leading
        gunsStack.spacing = 4
        gunsStack.translatesAutoresizingMaskIntoConstraints = false
        gunsStack.setContentHuggingPriority(.defaultLow, for: .vertical)

        reaperToggleButton.title = "Show RS3 Reaper layout"
        reaperToggleButton.bezelStyle = .rounded
        reaperToggleButton.setButtonType(.pushOnPushOff)
        reaperToggleButton.target = self
        reaperToggleButton.action = #selector(reaperToggleClicked(_:))
        reaperToggleButton.translatesAutoresizingMaskIntoConstraints = false

        reaperBox.orientation = .vertical
        reaperBox.alignment = .leading
        reaperBox.spacing = 6
        reaperBox.translatesAutoresizingMaskIntoConstraints = false
        reaperBox.isHidden = true
        let (reaperPanel, reaperConstraints) = buildReaperPanel()
        reaperBox.addArrangedSubview(reaperPanel)
        NSLayoutConstraint.activate(reaperConstraints)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Light gun mapping"), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 gun", controls: [gunP1Popup]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 gun", controls: [gunP2Popup]), to: stack)
        PrefsLayout.addFullWidth(mappingNote, to: stack)

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(separator, to: stack)

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Device identification"), to: stack)
        PrefsLayout.addFullWidth(detectDevicesButton, to: stack)
        PrefsLayout.addFullWidth(deviceStatusLabel, to: stack)
        PrefsLayout.addFullWidth(gunsStack, to: stack)
        PrefsLayout.addFullWidth(reaperToggleButton, to: stack)
        PrefsLayout.addFullWidth(reaperBox, to: stack)

        // The expanded Reaper panel is taller than the window; the tab
        // scrolls so the footer stays reachable.
        let container = FlippedView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = container
        addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            container.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            container.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            container.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// A flipped container so Auto Layout pins document content to the
    /// scroll view's top edge instead of its bottom.
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    // MARK: - Loading

    func load(config: AppConfig) {
        dextActive = config.gunDaemonEnabled
        let mappings = config.mameMappings ?? MAMEMappingConfig()
        selectPopup(gunP1Popup, index: mappings.lightGun.player1Index)
        selectPopup(gunP2Popup, index: mappings.lightGun.player2Index)
        replaceGunRows([gunListPlaceholder()])
    }

    /// Removes every arranged row and installs a fresh set.
    private func replaceGunRows(_ rows: [NSView]) {
        for view in gunsStack.arrangedSubviews {
            gunsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for row in rows {
            gunsStack.addArrangedSubview(row)
            // Activate after the row joins the stack: a width constraint to
            // the stack needs a common ancestor, or AppKit raises when it
            // is activated (and menu dispatch swallows the exception).
            row.widthAnchor.constraint(equalTo: gunsStack.widthAnchor).isActive = true
        }
    }

    private func selectPopup(_ popup: NSPopUpButton, index: Int) {
        let clamped = Swift.min(Swift.max(index, Self.popupRange.lowerBound), Self.popupRange.upperBound)
        popup.selectItem(at: clamped - Self.popupRange.lowerBound)
    }

    // MARK: - Values for config building

    var gunP1Device: String { String(Self.popupRange.lowerBound + gunP1Popup.indexOfSelectedItem) }
    var gunP2Device: String { String(Self.popupRange.lowerBound + gunP2Popup.indexOfSelectedItem) }

    // MARK: - Actions

    @objc private func gunPopupChanged(_ sender: NSPopUpButton) {
        delegate?.controllersTabMarkDirty()
    }

    @objc private func detectDevices(_ sender: NSButton) {
        detectDevicesButton.isEnabled = false
        deviceStatusLabel.stringValue = "Probing MAME device list…"
        onDetectDevices? { [weak self] result in
            // Delivered on the main actor by the window controller.
            guard let self else { return }
            self.detectDevicesButton.isEnabled = true
            switch result {
            case .success(let devices):
                self.applyDetection(devices)
            case .failure(let error):
                self.deviceStatusLabel.stringValue = error.localizedDescription
            }
            self.scanGuns()
        }
    }

    /// Prefills the player popups from a probe result. In virtual-HID
    /// mode each gun is its own MAME lightgun device (GUNCODE_1 = slot 1,
    /// GUNCODE_2 = slot 2), so the lightgun list maps straight onto the
    /// player popups. Without lightgun devices the probe falls back to
    /// the last two mice.
    private func applyDetection(_ devices: [MAMEInputListParser.Device]) {
        let lightguns = MAMEInputListParser.devices(devices, of: .lightgun)
            .sorted { $0.index < $1.index }
        let mice = MAMEInputListParser.devices(devices, of: .mouse)
        var parts: [String] = []
        if lightguns.count >= 2 {
            let p1 = lightguns[0].index
            let p2 = lightguns[1].index
            selectPopup(gunP1Popup, index: p1)
            selectPopup(gunP2Popup, index: p2)
            parts.append("\(lightguns.count) lightguns (guns set to \(p1) and \(p2))")
        } else if mice.count >= 2 {
            let p1 = mice[mice.count - 2].index
            let p2 = mice[mice.count - 1].index
            selectPopup(gunP1Popup, index: p1)
            selectPopup(gunP2Popup, index: p2)
            parts.append("\(mice.count) mice (guns set to \(p1) and \(p2))")
        } else if !lightguns.isEmpty || !mice.isEmpty {
            parts.append("gun devices missing — plug both guns in for gun detection")
        }
        deviceStatusLabel.stringValue = parts.isEmpty
            ? "MAME saw no guns or mice — plug the controllers in and try again."
            : "MAME saw \(parts.joined(separator: "; ")). Swap the two popups if the players come out reversed."
        delegate?.controllersTabMarkDirty()
    }

    /// Scans the USB bus for guns and rebuilds the identity list. Called
    /// after every probe so identity and MAME listing stay in sync.
    private func scanGuns() {
        onScanGuns? { [weak self] guns in
            guard let self else { return }
            self.replaceGunRows(self.gunRows(for: guns))
        }
    }

    private func gunRows(for guns: [DetectedGun]) -> [NSView] {
        guard !guns.isEmpty else {
            return [gunListPlaceholder()]
        }
        return guns.map { gun in
            let row = NSStackView()
            row.orientation = .vertical
            row.alignment = .leading
            row.spacing = 2
            row.translatesAutoresizingMaskIntoConstraints = false

            let title = NSTextField(labelWithString: "\(gun.modelLabel) — \(gun.name)")
            title.font = .systemFont(ofSize: 12, weight: .semibold)
            title.lineBreakMode = .byTruncatingTail
            title.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(title)

            let detail = NSTextField(wrappingLabelWithString: statusLines(for: gun).joined(separator: " "))
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(detail)
            return row
        }
    }

    /// One line per fact worth showing about a detected device.
    private func statusLines(for gun: DetectedGun) -> [String] {
        var lines: [String] = []
        switch gun.model {
        case .virtualGunMouse:
            if let slot = gun.virtualSlot {
                lines.append("Virtual gun mouse for slot \(slot) — MAME registers it as lightgun device GUNCODE_\(slot).")
            }
        case .virtualGunStick:
            if let slot = gun.virtualSlot {
                lines.append("Virtual gun stick for slot \(slot) — carries the gun's buttons for joystick ports.")
            }
        case .rs3Reaper:
            lines.append("RS3 Reaper gun: absolute mouse + keyboard + joystick interfaces (manual §5.3.5).")
            lines.append("Its keys identify the DIP player position: arrow keys mean 1P, the 2P key set types letters only (the layouts share \"Y\", which classifies neither).")
        case .retroShooter:
            lines.append("Retro Shooter gun: absolute mouse + keyboard. D-pad arrows = player 2 gun, letters = player 1 gun.")
        case .unknown:
            lines.append("No Mamer profile for this device.")
        }
        if gun.seizedByDext {
            lines.append("Seized by the MamerGunHID system extension — MAME never sees this device directly; its virtual pair above does.")
        }
        if let player = gun.player {
            lines.append("Gun switch reads player \(player).")
        }
        return lines
    }

    private func gunListPlaceholder() -> NSView {
        let label = NSTextField(wrappingLabelWithString: "No guns scanned yet. Click Detect devices to run the MAME probe and the USB scan.")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    // MARK: - Reaper layout panel

    @objc private func reaperToggleClicked(_ sender: NSButton) {
        reaperBox.isHidden = sender.state != .on
    }

    /// Builds the expandable Reaper panel once: input-mode note, the
    /// schematic drawing, and one row per control. Returns the panel plus
    /// width constraints that pair subviews with `reaperBox`; the caller
    /// activates them once the panel is inside `reaperBox`, because
    /// activating a constraint with no common ancestor raises an exception.
    private func buildReaperPanel() -> (panel: NSView, deferredConstraints: [NSLayoutConstraint]) {
        var deferred: [NSLayoutConstraint] = []
        let panel = NSStackView()
        panel.orientation = .vertical
        panel.alignment = .leading
        panel.spacing = 8
        panel.translatesAutoresizingMaskIntoConstraints = false

        let modeNote = NSTextField(wrappingLabelWithString: RS3ReaperProfile.inputModeNote)
        modeNote.font = .systemFont(ofSize: 11)
        modeNote.textColor = .secondaryLabelColor
        modeNote.translatesAutoresizingMaskIntoConstraints = false
        deferred.append(modeNote.widthAnchor.constraint(equalTo: reaperBox.widthAnchor))
        panel.addArrangedSubview(modeNote)

        let drawing = ReaperLayoutView(frame: NSRect(x: 0, y: 0, width: 480, height: 240))
        drawing.translatesAutoresizingMaskIntoConstraints = false
        drawing.widthAnchor.constraint(equalToConstant: 480).isActive = true
        drawing.heightAnchor.constraint(equalToConstant: 240).isActive = true
        panel.addArrangedSubview(drawing)

        for control in RS3ReaperProfile.controls {
            let (row, rowConstraint) = controlRow(for: control)
            deferred.append(rowConstraint)
            panel.addArrangedSubview(row)
        }

        let gamepadLabel = NSTextField(labelWithString: "Gamepad role (NES-style play)")
        gamepadLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        gamepadLabel.translatesAutoresizingMaskIntoConstraints = false
        panel.addArrangedSubview(gamepadLabel)

        let gamepadNote = NSTextField(wrappingLabelWithString: RS3ReaperProfile.gamepadModeNote)
        gamepadNote.font = .systemFont(ofSize: 11)
        gamepadNote.textColor = .secondaryLabelColor
        gamepadNote.translatesAutoresizingMaskIntoConstraints = false
        deferred.append(gamepadNote.widthAnchor.constraint(equalTo: reaperBox.widthAnchor))
        panel.addArrangedSubview(gamepadNote)
        return (panel, deferred)
    }

    private func controlRow(for control: GunControl) -> (row: NSView, widthConstraint: NSLayoutConstraint) {
        let row = NSStackView()
        row.orientation = .vertical
        row.alignment = .leading
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        let widthConstraint = row.widthAnchor.constraint(equalTo: reaperBox.widthAnchor)

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .firstBaseline
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let name = NSTextField(labelWithString: control.name)
        name.font = .systemFont(ofSize: 12, weight: .semibold)
        name.translatesAutoresizingMaskIntoConstraints = false
        name.widthAnchor.constraint(equalToConstant: 170).isActive = true
        header.addArrangedSubview(name)

        let inputs = NSTextField(labelWithString: control.defaultInputs.joined(separator: "  ·  "))
        inputs.font = .systemFont(ofSize: 11)
        inputs.textColor = .secondaryLabelColor
        inputs.lineBreakMode = .byWordWrapping
        inputs.maximumNumberOfLines = 0
        inputs.translatesAutoresizingMaskIntoConstraints = false
        header.addArrangedSubview(inputs)

        let ports = NSTextField(labelWithString: control.mamePorts.isEmpty ? "—" : control.mamePorts.joined(separator: ", "))
        ports.font = .systemFont(ofSize: 11, weight: .medium)
        ports.textColor = .labelColor
        ports.translatesAutoresizingMaskIntoConstraints = false
        ports.widthAnchor.constraint(equalToConstant: 150).isActive = true
        header.addArrangedSubview(ports)

        row.addArrangedSubview(header)

        if let note = control.note {
            let noteLabel = NSTextField(wrappingLabelWithString: note)
            noteLabel.font = .systemFont(ofSize: 10)
            noteLabel.textColor = .tertiaryLabelColor
            noteLabel.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(noteLabel)
        }
        return (row, widthConstraint)
    }
}
