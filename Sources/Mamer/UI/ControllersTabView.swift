import AppKit
import GunCalibrationLib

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
    /// JOYCODE indices for the virtual gun sticks. Index 0 = unassigned:
    /// the ctrlr file skips stick sequences until Detect pins them.
    private let gunStickP1Popup = NSPopUpButton()
    private let gunStickP2Popup = NSPopUpButton()
    private let detectDevicesButton = NSButton()
    private let deviceStatusLabel = NSTextField(wrappingLabelWithString: "")
    /// Rows describing the guns found by the last scan; rebuilt per scan.
    private let gunsStack = NSStackView()
    private let reaperToggleButton = NSButton()
    private let reaperBox = NSStackView()
    /// True while the MamerGunHID system extension claims the real guns,
    /// which changes what the scan reports and how rows are annotated.
    private var dextActive = false
    /// Per-control rebindings (captured raw inputs + per-backend
    /// targets); read by the window controller when the draft config is
    /// built.
    var reaperBindings = ReaperBindingConfig()
    /// Live capture session for the rebind flow, plus the control id
    /// waiting for a press.
    private var captureSession: RebindCaptureSession?
    private var capturingControlID: String?
    /// Per-control rebind rows, kept so actions can find their control.
    private var rebindRows: [(id: String, popup: NSPopUpButton, button: NSButton)] = []
    /// Emulator backends the Reaper panel can bind for; the popup picks
    /// which backend's targets the control rows edit.
    private let backendPopup = NSPopUpButton()
    private var backendOptions: [(id: String, label: String)] = []
    private var selectedBackend = "mame"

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

        for popup in [gunStickP1Popup, gunStickP2Popup] {
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.target = self
            popup.action = #selector(gunPopupChanged(_:))
            popup.addItem(withTitle: "Unassigned")
            for index in Self.popupRange {
                popup.addItem(withTitle: "Gun stick \(index) (JOYCODE_\(index))")
            }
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
        rebuildReaperPanel()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Light gun mapping"), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 gun", controls: [gunP1Popup]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 gun", controls: [gunP2Popup]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 1 gun stick", controls: [gunStickP1Popup]), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("Player 2 gun stick", controls: [gunStickP2Popup]), to: stack)
        let stickNote = NSTextField(wrappingLabelWithString: "Gun sticks carry the keyboard buttons (front barrel, rear barrel) and d-pad as joystick buttons and hat. Pin them with Detect devices; until then the ctrlr file leaves stick-driven ports alone.")
        stickNote.font = .systemFont(ofSize: 11)
        stickNote.textColor = .secondaryLabelColor
        stickNote.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(stickNote, to: stack)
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
        selectStickPopup(gunStickP1Popup, index: mappings.gunSticks?.player1Index)
        selectStickPopup(gunStickP2Popup, index: mappings.gunSticks?.player2Index)
        replaceGunRows([gunListPlaceholder()])
        reaperBindings = config.reaperBindings ?? ReaperBindingConfig()
        backendOptions = config.availableEmulators()
            .filter { GunTargetCatalog.options(forBackend: $0.id).isEmpty == false }
            .map { ($0.id, $0.displayName) }
        if backendOptions.isEmpty {
            backendOptions = [("mame", "MAME")]
        }
        if !backendOptions.contains(where: { $0.id == selectedBackend }) {
            selectedBackend = backendOptions[0].id
        }
        backendPopup.removeAllItems()
        backendPopup.addItems(withTitles: backendOptions.map(\.label))
        if let index = backendOptions.firstIndex(where: { $0.id == selectedBackend }) {
            backendPopup.selectItem(at: index)
        }
        rebuildReaperPanel()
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

    /// Selects a stick popup item; nil index = "Unassigned" (item 0).
    private func selectStickPopup(_ popup: NSPopUpButton, index: Int?) {
        guard let index else {
            popup.selectItem(at: 0)
            return
        }
        let clamped = Swift.min(Swift.max(index, Self.popupRange.lowerBound), Self.popupRange.upperBound)
        popup.selectItem(at: clamped - Self.popupRange.lowerBound + 1)
    }

    // MARK: - Values for config building

    var gunP1Device: String { String(Self.popupRange.lowerBound + gunP1Popup.indexOfSelectedItem) }
    var gunP2Device: String { String(Self.popupRange.lowerBound + gunP2Popup.indexOfSelectedItem) }
    /// Empty when the stick popup reads "Unassigned"; otherwise the
    /// JOYCODE number.
    var gunStickP1Device: String {
        gunStickP1Popup.indexOfSelectedItem == 0 ? "" : String(Self.popupRange.lowerBound + gunStickP1Popup.indexOfSelectedItem - 1)
    }
    var gunStickP2Device: String {
        gunStickP2Popup.indexOfSelectedItem == 0 ? "" : String(Self.popupRange.lowerBound + gunStickP2Popup.indexOfSelectedItem - 1)
    }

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
        // Gun sticks: match joysticks by name ("Mamer Gun N Stick") so
        // slot N maps to the right JOYCODE. No match means unassigned —
        // never guess, a fight stick must not fire a gun's START.
        let sticks = MAMEInputListParser.devices(devices, of: .joystick)
        let gunSlotPattern = try? NSRegularExpression(pattern: "Gun ([12]) Stick")
        var stickIndexBySlot: [Int: Int] = [:]
        for stick in sticks {
            let name = stick.name as NSString
            guard let match = gunSlotPattern?.firstMatch(in: stick.name, range: NSRange(location: 0, length: name.length)),
                  let slotRange = Range(match.range(at: 1), in: stick.name),
                  let slot = Int(stick.name[slotRange]) else { continue }
            stickIndexBySlot[slot] = stick.index
        }
        if let p1 = stickIndexBySlot[1] {
            selectStickPopup(gunStickP1Popup, index: p1)
        }
        if let p2 = stickIndexBySlot[2] {
            selectStickPopup(gunStickP2Popup, index: p2)
        }
        if stickIndexBySlot.isEmpty, !sticks.isEmpty {
            parts.append("\(sticks.count) joysticks listed, but no gun sticks matched by name — plug the guns in and re-run Detect")
        } else if !stickIndexBySlot.isEmpty {
            parts.append("gun sticks set to \(stickIndexBySlot[1].map(String.init) ?? "—") and \(stickIndexBySlot[2].map(String.init) ?? "—")")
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
            lines.append("Its keys identify the DIP player position: arrow keys mean 1P, the 2P key set types letters only (the layouts share \"Y\" and \"6\", which classify neither).")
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

    /// Note under the control rows for the selected backend.
    private var backendNote: String {
        switch selectedBackend {
        case "mame":
            return "Defaults: trigger = BUTTON1, side button + foot pedal = BUTTON2 (the port Time Crisis names \"Pedal\"), magazine = BUTTON3, front barrel = START (START1 on the P1 gun, START2 on the P2 gun). Pick \"—\" to unbind a control — the ctrlr file then leaves that port alone. Key-based controls (front barrel, rear barrel) reach MAME only through the gun stick, so run Detect devices first to pin the stick JOYCODEs."
        default:
            return "Targets are saved per system in the config. Per-system config writers (PCSX2, DuckStation, RPCSX2, RetroArch) land one backend at a time — until a backend's writer exists, its targets are stored but not applied."
        }
    }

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

        // Backend picker: which system's targets the rows below edit.
        let backendRow = NSStackView()
        backendRow.orientation = .horizontal
        backendRow.alignment = .firstBaseline
        backendRow.spacing = 8
        backendRow.translatesAutoresizingMaskIntoConstraints = false
        let backendLabel = NSTextField(labelWithString: "Bind gun buttons for:")
        backendLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        backendLabel.translatesAutoresizingMaskIntoConstraints = false
        backendRow.addArrangedSubview(backendLabel)
        backendPopup.translatesAutoresizingMaskIntoConstraints = false
        backendPopup.target = self
        backendPopup.action = #selector(reaperBackendChanged(_:))
        backendRow.addArrangedSubview(backendPopup)
        panel.addArrangedSubview(backendRow)

        for control in RS3ReaperProfile.controls {
            let (row, rowConstraint) = controlRow(for: control, binding: reaperBindings.binding(for: control.id))
            deferred.append(rowConstraint)
            panel.addArrangedSubview(row)
        }

        let portNote = NSTextField(wrappingLabelWithString: backendNote)
        portNote.font = .systemFont(ofSize: 10)
        portNote.textColor = .tertiaryLabelColor
        portNote.translatesAutoresizingMaskIntoConstraints = false
        deferred.append(portNote.widthAnchor.constraint(equalTo: reaperBox.widthAnchor))
        panel.addArrangedSubview(portNote)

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

    private func controlRow(for control: GunControl, binding: ReaperControlBinding?) -> (row: NSView, widthConstraint: NSLayoutConstraint) {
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

        // Default inputs plus the captured raw input when rebound.
        var inputLines = control.defaultInputs
        if let raw = binding?.rawInput {
            inputLines = ["Captured: \(raw.displayName)"] + inputLines
        }
        let inputs = NSTextField(labelWithString: inputLines.joined(separator: "  ·  "))
        inputs.font = .systemFont(ofSize: 11)
        inputs.textColor = binding?.rawInput != nil ? .labelColor : .secondaryLabelColor
        inputs.lineBreakMode = .byWordWrapping
        inputs.maximumNumberOfLines = 0
        inputs.translatesAutoresizingMaskIntoConstraints = false
        header.addArrangedSubview(inputs)

        row.addArrangedSubview(header)

        // Button controls get a backend target popup and a rebind button.
        if control.kind == .button {
            let popup = NSPopUpButton()
            popup.translatesAutoresizingMaskIntoConstraints = false
            popup.target = self
            popup.action = #selector(reaperPortChanged(_:))
            let options = GunTargetCatalog.options(forBackend: selectedBackend)
            popup.addItem(withTitle: "—")
            popup.addItems(withTitles: options.map(\.label))
            let selectedToken = binding?.target(forBackend: selectedBackend)
                ?? (selectedBackend == "mame" ? ReaperBindingConfig.suggestedMAMEPort(for: control) : nil)
            if let token = selectedToken,
               let index = options.firstIndex(where: { $0.token == token }) {
                popup.selectItem(at: index + 1)
            }
            header.addArrangedSubview(popup)

            let rebindButton = NSButton()
            rebindButton.title = "Rebind…"
            rebindButton.bezelStyle = .rounded
            rebindButton.target = self
            rebindButton.action = #selector(reaperRebindClicked(_:))
            rebindButton.translatesAutoresizingMaskIntoConstraints = false
            header.addArrangedSubview(rebindButton)

            if capturingControlID == control.id {
                rebindButton.title = "Press a gun button…"
                rebindButton.isEnabled = false
            }
            rebindRows.append((id: control.id, popup: popup, button: rebindButton))
        }

        if let note = control.note {
            let noteLabel = NSTextField(wrappingLabelWithString: note)
            noteLabel.font = .systemFont(ofSize: 10)
            noteLabel.textColor = .tertiaryLabelColor
            noteLabel.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(noteLabel)
        }
        return (row, widthConstraint)
    }

    // MARK: - Reaper rebinding

    /// Rebuilds the Reaper panel rows so bindings and capture state show
    /// up after every change.
    private func rebuildReaperPanel() {
        rebindRows.removeAll()
        for view in reaperBox.arrangedSubviews {
            reaperBox.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let (panel, deferredConstraints) = buildReaperPanel()
        reaperBox.addArrangedSubview(panel)
        // The panel joins the stack before its width constraints activate:
        // activating a constraint with no common ancestor raises.
        NSLayoutConstraint.activate(deferredConstraints)
    }

    @objc private func reaperBackendChanged(_ sender: NSPopUpButton) {
        guard sender.indexOfSelectedItem >= 0,
              sender.indexOfSelectedItem < backendOptions.count else { return }
        selectedBackend = backendOptions[sender.indexOfSelectedItem].id
        rebuildReaperPanel()
    }

    @objc private func reaperPortChanged(_ sender: NSPopUpButton) {
        guard let row = rebindRows.first(where: { $0.popup === sender }) else { return }
        let options = GunTargetCatalog.options(forBackend: selectedBackend)
        let token: String?
        if sender.indexOfSelectedItem > 0, sender.indexOfSelectedItem - 1 < options.count {
            token = options[sender.indexOfSelectedItem - 1].token
        } else {
            token = nil
        }
        reaperBindings.controls[row.id, default: ReaperControlBinding()].setTarget(token, forBackend: selectedBackend)
        delegate?.controllersTabMarkDirty()
    }

    @objc private func reaperRebindClicked(_ sender: NSButton) {
        guard let row = rebindRows.first(where: { $0.button === sender }) else { return }
        guard captureSession == nil else { return }
        capturingControlID = row.id
        rebuildReaperPanel()
        let session = RebindCaptureSession()
        captureSession = session
        session.onCapture = { [weak self] input in
            guard let self else { return }
            self.captureSession = nil
            let controlID = self.capturingControlID
            self.capturingControlID = nil
            if let controlID, let input {
                self.reaperBindings.controls[controlID, default: ReaperControlBinding()].rawInput = input
                self.delegate?.controllersTabMarkDirty()
            }
            self.rebuildReaperPanel()
        }
        session.start()
    }
}
