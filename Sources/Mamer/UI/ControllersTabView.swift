import AppKit
import GunCalibrationLib

/// The window controller's concern the Controllers tab delegates upward.
@MainActor
protocol ControllersTabViewDelegate: AnyObject {
    func controllersTabMarkDirty()
}

/// Controllers tab: the global MAME controls, applied to every MAME game
/// through the ctrlr file's default system. Assigns each player slot to a
/// MAME lightgun device (GUNCODE_<n>), edits the global port overrides,
/// lists the games that override controls in Get Info, identifies the
/// guns attached to the machine by model and PID, and lists the RS3
/// Reaper controls with their default inputs and bindings.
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
    /// Per-control rebindings (captured raw inputs + per-backend
    /// targets); read by the window controller when the draft config is
    /// built.
    var reaperBindings = ReaperBindingConfig()
    /// Live capture session for the rebind flow, plus the control id
    /// waiting for a press.
    private var captureSession: RebindCaptureSession?
    private let makeCaptureSession: @MainActor () -> RebindCaptureSession
    private var capturingControlID: String?
    /// Per-control rebind rows, kept so actions can find their control.
    private var rebindRows: [(id: String, popup: NSPopUpButton, button: NSButton)] = []
    /// Emulator backends the Reaper panel can bind for; the popup picks
    /// which backend's targets the control rows edit.
    private let backendPopup = NSPopUpButton()
    private var backendOptions: [(id: String, label: String)] = []
    private var selectedBackend = BackendID.mame
    /// Global MAME port overrides (the ctrlr file's default system).
    private let portEditor = MAMEPortOverridesEditorView()
    private let rebindPadButton = NSButton()
    private let padConsolePopup = NSPopUpButton()
    /// Opens the pad layout editor; nil before the library services exist.
    var padLayouts: PadLayoutPresenter? {
        didSet { reloadPadConsoles() }
    }
    /// 3D gun above the Reaper control rows; built the first time the
    /// panel opens, because loading the model takes a moment.
    private var reaperModelView: ControllerModelView?
    /// The Reaper control picked on the 3D gun; its row is tinted.
    private var selectedReaperControlID: String?
    /// One line per game with per-game overrides; rebuilt on load.
    private let perGameStack = NSStackView()

    /// The per-game MAME control overrides, keyed by rom set name, for
    /// the read-only list. Wired by the window controller; nil before the
    /// library services exist.
    var perGameOverrides: (() -> [String: MAMEGameMapping])?

    /// Number of MAME lightgun device entries shown in each player popup.
    private static let popupRange = 1...6

    /// Runs the MAME input probe and reports the device listing MAME sees.
    /// The window controller parses it and prefills the popups.
    var onDetectDevices: ((@escaping @MainActor (Result<[MAMEInputListParser.Device], Error>) -> Void) -> Void)?
    /// Scans the USB HID bus for physical guns and virtual devices. The
    /// window controller supplies the persisted player classifications.
    var onScanGuns: ((@escaping ([DetectedGun]) -> Void) -> Void)?

    /// - Parameter makeCaptureSession: builds the HID capture session of one
    ///   rebind; injectable so the flow can run without hardware.
    init(
        frame frameRect: NSRect = .zero,
        makeCaptureSession: @escaping @MainActor () -> RebindCaptureSession = { RebindCaptureSession() }
    ) {
        self.makeCaptureSession = makeCaptureSession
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

        reaperToggleButton.title = "Show RS3 Reaper controls"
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

        portEditor.onEdit = { [weak self] in
            self?.delegate?.controllersTabMarkDirty()
        }
        perGameStack.orientation = .vertical
        perGameStack.alignment = .leading
        perGameStack.spacing = 4
        perGameStack.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        addPadLayoutSection(to: stack)
        PrefsLayout.addFullWidth(secondaryNote("These are the global MAME controls: Mamer writes them to the default system of its ctrlr file (ctrlr/mamer.cfg), so they apply to every MAME game it launches with that file. A game can override devices and ports in its Get Info window (Controls section); anything it does not override uses these settings."), to: stack)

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

        PrefsLayout.addFullWidth(Self.separator(), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Global port overrides"), to: stack)
        PrefsLayout.addFullWidth(secondaryNote("Set the input sequence MAME reads for any port in every game, for example P1_BUTTON1 = KEYCODE_A OR JOYCODE_1_BUTTON1. A port listed here replaces what Mamer would generate for it; NONE unbinds it. Setting any override passes the ctrlr file to every MAME game."), to: stack)
        PrefsLayout.addFullWidth(portEditor, to: stack)

        PrefsLayout.addFullWidth(Self.separator(), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Per-game overrides"), to: stack)
        PrefsLayout.addFullWidth(perGameStack, to: stack)

        PrefsLayout.addFullWidth(Self.separator(), to: stack)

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

    private static func separator() -> NSBox {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        return separator
    }

    private func secondaryNote(_ text: String) -> NSTextField {
        let note = NSTextField(wrappingLabelWithString: text)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false
        return note
    }

    /// A flipped container so Auto Layout pins document content to the
    /// scroll view's top edge instead of its bottom.
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    // MARK: - Loading

    func load(config: AppConfig) {
        let mappings = config.mameMappings ?? MAMEMappingConfig()
        selectPopup(gunP1Popup, index: mappings.lightGun.player1Index)
        selectPopup(gunP2Popup, index: mappings.lightGun.player2Index)
        selectStickPopup(gunStickP1Popup, index: mappings.gunSticks?.player1Index)
        selectStickPopup(gunStickP2Popup, index: mappings.gunSticks?.player2Index)
        replaceGunRows([gunListPlaceholder()])
        portEditor.load(config.mamePortOverrides)
        refreshPerGameList()
        reaperBindings = config.reaperBindings ?? ReaperBindingConfig()
        backendOptions = config.availableEmulators()
            .filter { GunTargetCatalog.options(forBackend: $0.id).isEmpty == false }
            .map { ($0.id, $0.displayName) }
        if backendOptions.isEmpty {
            backendOptions = [(BackendID.mame, "MAME")]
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

    /// The tab's values as the controls hold them, unvalidated. A stick
    /// popup reading "Unassigned" yields an empty entry.
    var draft: ControllersDraft {
        ControllersDraft(
            mameMappings: MAMEMappingDraft(
                pairs: [.lightGun: MAMEMappingDraft.Pair(
                    player1: Self.gunDevice(of: gunP1Popup),
                    player2: Self.gunDevice(of: gunP2Popup)
                )],
                gunSticks: MAMEMappingDraft.Pair(
                    player1: Self.stickDevice(of: gunStickP1Popup),
                    player2: Self.stickDevice(of: gunStickP2Popup)
                )
            ),
            reaperBindings: reaperBindings,
            mamePorts: portEditor.editedRows
        )
    }

    private static func gunDevice(of popup: NSPopUpButton) -> String {
        String(popupRange.lowerBound + popup.indexOfSelectedItem)
    }

    /// Empty when the popup reads "Unassigned"; otherwise the JOYCODE number.
    private static func stickDevice(of popup: NSPopUpButton) -> String {
        popup.indexOfSelectedItem == 0 ? "" : String(popupRange.lowerBound + popup.indexOfSelectedItem - 1)
    }

    // MARK: - Gamepad layouts

    /// Layouts are saved by their own sheet at once, not with this
    /// window's settings.
    private func addPadLayoutSection(to stack: NSStackView) {
        padConsolePopup.setAccessibilityLabel("Console")
        PrefsLayout.configureButton(rebindPadButton, title: "Edit Buttons…", target: self, action: #selector(rebindPadClicked(_:)))
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Gamepads"), to: stack)
        PrefsLayout.addFullWidth(secondaryNote("Choose the pad each player uses and what its buttons do on each system. A game can have its own changes in its Get Info window. Emulators whose games you play without choosing a pad here keep their own settings."), to: stack)
        PrefsLayout.addFullWidth(PrefsLayout.labeledRow("System", controls: [padConsolePopup, rebindPadButton]), to: stack)
        PrefsLayout.addFullWidth(Self.separator(), to: stack)
        reloadPadConsoles()
    }

    private func reloadPadConsoles() {
        padConsolePopup.removeAllItems()
        padConsolePopup.addItems(withTitles: padLayouts?.consoles.map(\.title) ?? [])
        rebindPadButton.isEnabled = padConsolePopup.numberOfItems > 0
    }

    @objc private func rebindPadClicked(_ sender: NSButton) {
        guard let window, let padLayouts else { return }
        let consoles = padLayouts.consoles
        guard consoles.indices.contains(padConsolePopup.indexOfSelectedItem) else { return }
        padLayouts.editConsole(consoles[padConsolePopup.indexOfSelectedItem], on: window)
    }

    // MARK: - Per-game overrides

    /// Lists the games with per-game control overrides; editing happens
    /// in each game's Get Info, which writes straight to the store.
    private func refreshPerGameList() {
        for view in perGameStack.arrangedSubviews {
            perGameStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let lines = PerGameControlsSummary.lines(for: perGameOverrides?() ?? [:])
        let texts = lines.isEmpty
            ? ["No game overrides its controls."]
            : lines
        for text in texts {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            perGameStack.addArrangedSubview(label)
        }
        let hint = NSTextField(wrappingLabelWithString: "To add or change a game's overrides, select the game in the library and choose Get Info, then Edit Controls… (ports) or the MAME devices fields.")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .tertiaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false
        perGameStack.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: perGameStack.widthAnchor).isActive = true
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

    /// Prefills the player popups from a probe result; the assignment
    /// rules live in `GunDeviceSelection`.
    private func applyDetection(_ devices: [MAMEInputListParser.Device]) {
        let selection = GunDeviceSelection.resolve(devices: devices)
        if let p1 = selection.gunPlayer1, let p2 = selection.gunPlayer2 {
            selectPopup(gunP1Popup, index: p1)
            selectPopup(gunP2Popup, index: p2)
        }
        if let p1 = selection.stickPlayer1 {
            selectStickPopup(gunStickP1Popup, index: p1)
        }
        if let p2 = selection.stickPlayer2 {
            selectStickPopup(gunStickP2Popup, index: p2)
        }
        deviceStatusLabel.stringValue = selection.statusText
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

            let detail = NSTextField(wrappingLabelWithString: GunDeviceStatusCopy.lines(for: gun).joined(separator: " "))
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.translatesAutoresizingMaskIntoConstraints = false
            row.addArrangedSubview(detail)
            return row
        }
    }

    private func gunListPlaceholder() -> NSView {
        let label = NSTextField(wrappingLabelWithString: "No guns scanned yet. Click Detect devices to run the MAME probe and the USB scan.")
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    // MARK: - Reaper controls panel

    /// Note under the control rows for the selected backend.
    private var backendNote: String {
        switch selectedBackend {
        case BackendID.mame:
            return "Defaults: trigger = BUTTON1, side button + foot pedal = BUTTON2 (the port Time Crisis names \"Pedal\"), magazine = BUTTON3, front barrel = START (START1 on the P1 gun, START2 on the P2 gun). Pick \"—\" to unbind a control — the ctrlr file then leaves that port alone. Key-based controls (front barrel, rear barrel) reach MAME only through the gun stick, so run Detect devices first to pin the stick JOYCODEs."
        default:
            return "Targets are saved per system in the config. Per-system config writers (PCSX2, DuckStation, RPCSX2, RetroArch) land one backend at a time — until a backend's writer exists, its targets are stored but not applied."
        }
    }

    @objc private func reaperToggleClicked(_ sender: NSButton) {
        if sender.state == .on, reaperModelView == nil {
            reaperModelView = makeReaperModelView()
            rebuildReaperPanel()
        }
        reaperBox.isHidden = sender.state != .on
    }

    private func makeReaperModelView() -> ControllerModelView? {
        let model = ControllerModelView(descriptor: .rs3Reaper)
        guard model.hasModel else { return nil }
        model.onSelect = { [weak self] id in
            self?.selectedReaperControlID = id
            self?.rebuildReaperPanel()
        }
        NSLayoutConstraint.activate([
            model.widthAnchor.constraint(equalToConstant: 480),
            model.heightAnchor.constraint(equalToConstant: 320),
        ])
        return model
    }

    /// Builds the expandable Reaper panel once: input-mode note, the
    /// backend picker, and the control grid. Returns the panel plus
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

        if let reaperModelView {
            // A control waiting for a press outranks the clicked one.
            reaperModelView.selectedControlID = capturingControlID ?? selectedReaperControlID
            panel.addArrangedSubview(reaperModelView)
        }
        panel.addArrangedSubview(controlGrid())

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

    /// Every Reaper control in one grid: its name, the inputs it sends by
    /// default, and what it drives on the selected backend. Button
    /// controls get a target popup and a Rebind button; the others list
    /// the MAME ports they usually drive. A control's note sits under its
    /// row.
    private func controlGrid() -> NSGridView {
        let targetTitle = selectedBackend == BackendID.mame ? "MAME port" : "Target"
        var rows: [[NSView]] = [[
            gridHeader("Control"), gridHeader("Default input"), gridHeader(targetTitle), NSGridCell.emptyContentView,
        ]]
        var noteRows: [Int] = []
        for control in RS3ReaperProfile.controls {
            rows.append(controlCells(for: control, binding: reaperBindings.binding(for: control.id)))
            if let note = control.note {
                let noteLabel = gridText(note, size: 10, color: .tertiaryLabelColor)
                noteLabel.preferredMaxLayoutWidth = 480
                rows.append([NSGridCell.emptyContentView, noteLabel, NSGridCell.emptyContentView, NSGridCell.emptyContentView])
                noteRows.append(rows.count - 1)
            }
        }
        let grid = NSGridView(views: rows)
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 6
        grid.columnSpacing = 12
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).width = 160
        for index in noteRows {
            // The note spans the input and target columns.
            grid.row(at: index).mergeCells(in: NSRange(location: 1, length: 3))
            grid.row(at: index).topPadding = -4
        }
        return grid
    }

    private func controlCells(for control: GunControl, binding: ReaperControlBinding?) -> [NSView] {
        let isSelected = control.id == (capturingControlID ?? selectedReaperControlID)
        let name = gridText(
            control.name, size: 12, weight: .semibold,
            color: isSelected ? .controlAccentColor : .labelColor
        )
        name.preferredMaxLayoutWidth = 160

        // Default inputs plus the captured raw input when rebound.
        var inputLines = control.defaultInputs
        if let raw = binding?.rawInput {
            inputLines = ["Captured: \(raw.displayName)"] + inputLines
        }
        let inputs = gridText(
            inputLines.joined(separator: "\n"),
            size: 11,
            color: binding?.rawInput != nil ? .labelColor : .secondaryLabelColor
        )

        guard control.kind == .button else {
            // Not rebindable: show the ports the control usually drives.
            let ports = selectedBackend == BackendID.mame && !control.mamePorts.isEmpty
                ? control.mamePorts.joined(separator: ", ")
                : "—"
            return [name, inputs, gridText(ports, size: 11, color: .secondaryLabelColor), NSGridCell.emptyContentView]
        }

        let popup = NSPopUpButton()
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.target = self
        popup.action = #selector(reaperPortChanged(_:))
        popup.setAccessibilityLabel("\(control.name) target")
        let options = GunTargetCatalog.options(forBackend: selectedBackend)
        popup.addItem(withTitle: "—")
        popup.addItems(withTitles: options.map(\.label))
        let selectedToken = binding?.target(forBackend: selectedBackend)
            ?? (selectedBackend == BackendID.mame ? ReaperBindingConfig.suggestedMAMEPort(for: control) : nil)
        if let token = selectedToken,
           let index = options.firstIndex(where: { $0.token == token }) {
            popup.selectItem(at: index + 1)
        }

        let rebindButton = NSButton()
        rebindButton.title = "Rebind…"
        rebindButton.bezelStyle = .rounded
        rebindButton.target = self
        rebindButton.action = #selector(reaperRebindClicked(_:))
        rebindButton.translatesAutoresizingMaskIntoConstraints = false
        rebindButton.setAccessibilityLabel("Rebind \(control.name)")
        if capturingControlID == control.id {
            rebindButton.title = "Press a gun button…"
            rebindButton.isEnabled = false
        }
        rebindRows.append((id: control.id, popup: popup, button: rebindButton))
        return [name, inputs, popup, rebindButton]
    }

    private func gridHeader(_ text: String) -> NSTextField {
        gridText(text, size: 11, weight: .semibold, color: .secondaryLabelColor)
    }

    /// A wrapping grid label; the fixed preferred width keeps long default
    /// inputs from widening the grid past the tab.
    private func gridText(
        _ text: String,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.preferredMaxLayoutWidth = 240
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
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
        let session = makeCaptureSession()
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
