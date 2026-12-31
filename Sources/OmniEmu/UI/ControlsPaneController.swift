import AppKit
import AVFoundation
import GameController
import PlayerControl

/// What the controls pane reads devices with, and what it uses of the app.
@MainActor
struct ControlsPaneServices {
    let makePadMonitor: () -> PadPressMonitor
    let makeGunMonitor: () -> GunPressMonitor
    let makeMouseCapture: () -> MouseCapture
    let makeJoystickObserver: () -> JoystickConnectionObserver
    let mice: MouseListing
    let captureDevices: CaptureDeviceListing
    let bluetoothNames: BluetoothNameReading
    let keyNames: KeyNaming
    let accessibility: AccessibilityReading
    let links: LinkOpening
    let notifications: NotificationCenter
    /// Where the pane remembers what was shown last.
    let defaults: UserDefaults
    /// Holds the 3D models of the controllers.
    let resources: Bundle
}

/// Sets which pad each player uses and what its buttons do, laid out and
/// working like OpenEmu's controls preferences (see OpenEmu-LICENSE.txt):
/// the console's controller on the left; system, player, inputs and pad on
/// the right. Choose an input on the controller or in the list, press a
/// button on the pad, and it is set. If the user wants that, the next input
/// is chosen then. Edits are saved as they are made.
@MainActor
final class ControlsPaneController: NSViewController {
    /// Something whose controls can be set: a console, or one game.
    struct Subject {
        let scope: PadLayoutScope
        let title: String
        let playerCount: Int
        /// The pads its emulator would see.
        let listPads: @Sendable () async -> [ConnectedPad]
        /// Whether a device can stand in for a console controller.
        var takes: @Sendable (PadReference, String) -> Bool = { pad, _ in pad.isGamepad }
        /// Whether what a device's inputs do can be changed.
        var takesLayouts: @Sendable (PadReference) -> Bool = { _ in true }
        /// What wheels and joysticks do, numbered as its emulator does.
        var watchJoysticks: @Sendable () -> AsyncStream<[JoystickReading]> = { AsyncStream { $0.finish() } }
        /// Real controllers its emulator reads by itself, by the console
        /// controller they are.
        var realControllers: [String: RealController] = [:]
        var pairingHelp: PairingHelp?
        /// Nil when more than two players need no multitap.
        var multitap: MultitapPolicy?
        /// What its games can use of the Mac to hear or see the room.
        var capture: CaptureKind?
        /// Light guns (`ConsoleGunCatalog` keys) it can be played with.
        var guns: [String] = []
        /// Whether pads can be set too.
        var takesPads = true
        /// What takes the pads' layouts; nil keeps to the players' plain choices.
        var emulator: PadEmulator?

        /// Whether the keyboard plays, too.
        var takesKeyboard: Bool { emulator?.readsKeyboard == true }

        /// The gun to begin with: a light gun game is played with one.
        var firstGun: String? {
            if case .console = scope, takesPads { return nil }
            return guns.first
        }
    }

    private enum DefaultsKey {
        static let console = "controls.lastConsole"
        static let player = "controls.lastPlayer"
        static let continues = "controls.continuesToNextInput"
    }

    private let subjects: [Subject]
    private let store: PadLayoutStore
    /// Whose names the controllers go by.
    private let region: ConsoleNameRegion
    private let monitor: PadPressMonitor
    private let gunMonitor: GunPressMonitor
    private let mouse: MouseCapture
    private let defaults: UserDefaults

    private var subject: Subject
    private var connected: [PadReference] = []
    private var connectedMice: [ConnectedMouse] = []
    private let mouseLister: MouseListing
    private let captureLister: CaptureDeviceListing
    private let bluetoothNames: BluetoothNameReading
    /// What the user called their pads, by serial number.
    private var ownNames: [String: String] = [:]
    private(set) var player = 1
    /// The gun whose buttons are being set. Only a choice of what to look at:
    /// light gun games always launch with the guns on.
    private var chosenGun: String?
    private(set) var selectedInput: ConsoleInput?
    /// Whether the next press joins what works the input already.
    private var isAdding = false
    private var reader = PadPressReader()
    private var isWatchingWindow = false
    /// What gamepads and joysticks do comes from two places.
    private var state = PadState()
    private var tracker = JoystickPressTracker()
    private var joystickTask: Task<Void, Never>?
    private let connections: JoystickConnectionObserver
    private let keyNames: KeyNaming
    private let accessibility: AccessibilityReading
    private let links: LinkOpening
    private let notifications: NotificationCenter
    private var refreshTask: Task<Void, Never>?
    private var isListening = false

    private let stage: ControllerStageView
    private let subjectPopup = NSPopUpButton()
    private let playerPopup = NSPopUpButton()
    /// Shown for consoles that came with more than one controller.
    private let controllerPopup = NSPopUpButton()
    /// Shown to the players who need one.
    private let multitapPopup = NSPopUpButton()
    private let list = ControlsListView()
    private let padPopup = NSPopUpButton()
    /// Shown to a player with the keyboard, when there are several mice.
    private let mousePopup = NSPopUpButton()
    /// Shown for consoles with a microphone or camera, below the inputs.
    let captureMenu = CaptureMenu()
    /// Stands in for the list when there is nothing to set.
    private let note = NSTextField(wrappingLabelWithString: "")
    private let scroll = NSScrollView()
    /// Shown while the player uses the mouse.
    private let mouseButton = NSButton()
    private(set) lazy var continueCheckbox = NSButton(
        checkboxWithTitle: String(localized: "Continue to next input"), target: self, action: #selector(continuesChanged(_:))
    )

    /// - Parameter subjects: at least one; the popup offers them in order.
    init(
        subjects: [Subject],
        store: PadLayoutStore,
        services: ControlsPaneServices,
        region: ConsoleNameRegion = ConsoleNames.standard.region
    ) {
        precondition(!subjects.isEmpty)
        self.subjects = subjects
        self.store = store
        self.region = region
        monitor = services.makePadMonitor()
        gunMonitor = services.makeGunMonitor()
        mouse = services.makeMouseCapture()
        connections = services.makeJoystickObserver()
        accessibility = services.accessibility
        mouseLister = services.mice
        captureLister = services.captureDevices
        bluetoothNames = services.bluetoothNames
        keyNames = services.keyNames
        links = services.links
        notifications = services.notifications
        defaults = services.defaults
        stage = ControllerStageView(accessibility: services.accessibility, resources: services.resources, region: region)
        let last = defaults.string(forKey: DefaultsKey.console)
        subject = subjects.first { $0.scope.consoleKey == last } ?? subjects[0]
        super.init(nibName: nil, bundle: nil)
        player = Self.clamp(defaults.integer(forKey: DefaultsKey.player), to: subject)
        chosenGun = subject.firstGun
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private static func clamp(_ player: Int, to subject: Subject) -> Int {
        Swift.min(Swift.max(player, 1), subject.playerCount)
    }

    // MARK: - What is being edited

    /// Nil while a gun is shown.
    private var pad: PadReference? { gunKey == nil ? pad(of: player) : nil }

    private func pad(of player: Int) -> PadReference? {
        let key = padControllerKey(of: player)
        return subject.emulator.map { store.pad(forPlayer: player, playing: key, emulator: $0) }
            ?? store.pad(forPlayer: player, playing: key)
    }

    /// Leaves out the keyboard the first player has without choosing it.
    private func chosenPad(of player: Int) -> PadReference? {
        store.pad(forPlayer: player, playing: padControllerKey(of: player))
    }

    /// The real controller, when it is what the player has.
    private var realController: RealController? {
        subject.realControllers[controllerKey].flatMap { $0.reference == pad ? $0 : nil }
    }

    /// What works the shown controller.
    private var kind: PadKind? { gunKey == nil ? pad?.kind : .gun(slot: player) }

    /// Guns the shown player can have.
    private var gunChoices: [String] { GunSDLIdentity.slots.contains(player) ? subject.guns : [] }
    /// The gun shown in place of a console controller.
    private var gunKey: String? { chosenGun.flatMap { gunChoices.contains($0) ? $0 : nil } }

    private var controllerKey: String { gunKey ?? padControllerKey }
    /// The console controller the player's pad works.
    private var padControllerKey: String { padControllerKey(of: player) }
    private func padControllerKey(of player: Int) -> String {
        subject.emulator.map { store.controllerKey(for: subject.scope, player: player, emulator: $0) }
            ?? store.controllerKey(for: subject.scope, player: player)
    }
    private var padControllerChoices: [String] {
        guard subject.takesPads else { return [] }
        let key = subject.scope.consoleKey
        return subject.emulator?.takesOtherControllers == false ? [key] : ConsoleControllerCatalog.controllerKeys(forConsoleKey: key)
    }
    private var controllerChoices: [String] { padControllerChoices + gunChoices }

    /// The scope whose layout belongs to the player's console controller.
    private var layoutScope: PadLayoutScope { subject.scope.playedWith(controllerKey) }

    private var controlList: ControlList {
        ControlList(inputs: inputs)
    }

    /// What the shown controller has to bind. A gun is not the emulator's.
    private var inputs: [ConsoleInput] {
        let key = controllerKey
        let all = gunKey == nil ? subject.emulator?.inputs(ofController: key) ?? ConsoleInputCatalog.inputs(forConsoleKey: key)
            : ConsoleInputCatalog.inputs(forConsoleKey: key)
        // No button needs to blow into a real microphone.
        guard subject.capture == .microphone, store.captureChoice(.microphone) != .nothing else { return all }
        return all.filter { $0.id != CaptureChoice.blowInputID }
    }

    /// Nil while the player has no pad, or none that can be rebound.
    var editor: PadLayoutEditor? {
        guard let kind, realController == nil else { return nil }
        return PadLayoutEditor(
            inputs: inputs,
            inherited: store.inherited(by: layoutScope, player: player, kind: kind),
            bindings: store.bindings(for: layoutScope, player: player, kind: kind)
        )
    }

    private var takesLayout: Bool { gunKey != nil || pad.map(subject.takesLayouts) ?? false }

    private func edit(_ change: (inout PadLayoutEditor) -> Void) {
        guard let kind, takesLayout, var editor else { return }
        change(&editor)
        store.setBindings(editor.bindings, for: layoutScope, player: player, kind: kind)
    }

    // MARK: - View

    override func loadView() {
        configure(subjectPopup, String(localized: "System"), #selector(subjectChosen(_:)))
        configure(playerPopup, String(localized: "Player"), #selector(playerChosen(_:)))
        configure(controllerPopup, String(localized: "Console controller this player has"), #selector(controllerChosen(_:)))
        configure(multitapPopup, String(localized: "Whether the console has a multitap"), #selector(multitapChosen(_:)))
        multitapPopup.toolTip = """
        Players 3 and up need a multitap. It is plugged in only while one of them has a connected pad. Turn it off \
        for a game that stops answering its controllers.
        """
        configure(padPopup, String(localized: "Pad this player uses"), #selector(padChosen(_:)))
        configure(mousePopup, String(localized: "Mouse this player uses"), #selector(mouseChosen(_:)))
        captureMenu.onChoose = { [weak self] in self?.captureChosen($0) }
        captureMenu.onAllow = { [links] in links.open($0) }
        Self.fill(subjectPopup, with: subjects.map(\.title))
        subjectPopup.selectItem(at: subjects.firstIndex { $0.scope == subject.scope } ?? 0)

        stage.onSelect = { [weak self] in self?.chooseOnController($0) }
        list.onClick = { [weak self] in self?.toggle($0) }
        list.makeMenu = { [weak self] in self?.menu(for: $0) }
        monitor.onChange = { [weak self] in self?.gamepadsChanged($0) }
        gunMonitor.onChange = { [weak self] in self?.gunsChanged($0) }
        gunMonitor.onConnectionChange = { [weak self] in self?.reloadPadPopup() }
        connections.onChange = { [weak self] in self?.refreshPads() }
        mouse.onEnd = { [weak self] in self?.mouseEnded($0) }
        mouseButton.target = self
        mouseButton.action = #selector(captureMouse(_:))
        mouseButton.bezelStyle = .rounded
        mouseButton.controlSize = .small
        continueCheckbox.toolTip = String(localized: "After you set an input, the next one in the list is chosen by itself.")
        continueCheckbox.controlSize = .small
        continueCheckbox.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        continueCheckbox.state = continuesToNextInput ? .on : .off

        let root = ControlsPaneView()
        root.onKey = { [weak self] in self?.keyChanged($0, flags: $1, isDown: $2) ?? false }
        root.onEscape = { [weak self] in self?.clearSelected() ?? false }
        root.onBackgroundClick = { [weak self] in self?.select(nil) }
        let sidebar = makeSidebar()
        root.addSubview(stage)
        root.addSubview(sidebar)
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: root.topAnchor),
            stage.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            stage.widthAnchor.constraint(greaterThanOrEqualToConstant: 500),
            stage.heightAnchor.constraint(greaterThanOrEqualToConstant: 330),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 260),
        ])
        root.frame = NSRect(x: 0, y: 0, width: 760, height: 450)
        view = root
        reloadSubject()
    }

    private func configure(_ popup: NSPopUpButton, _ label: String, _ action: Selector) {
        popup.target = self
        popup.action = action
        popup.setAccessibilityLabel(label)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    /// Fills the menu directly: `addItem(withTitle:)` merges equal titles,
    /// and two pads of one kind have the same name.
    private static func fill(_ popup: NSPopUpButton, with titles: [String]) {
        popup.removeAllItems()
        for title in titles {
            popup.menu?.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
        }
    }

    private func makeSidebar() -> NSView {
        let heading = NSTextField(labelWithString: String(localized: "Gameplay Buttons"))
        heading.font = .systemFont(ofSize: 11, weight: .semibold)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        let content = NSView()
        for view in [scroll, note] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        list.autoresizingMask = [.width]
        let inputLabel = NSTextField(labelWithString: String(localized: "Input:"))
        inputLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        inputLabel.setContentHuggingPriority(.required, for: .horizontal)
        let input = NSStackView(views: [inputLabel, padPopup])
        input.spacing = 6

        let box = NSStackView(views: [
            playerPopup, controllerPopup, multitapPopup, Self.separator(), heading, content, continueCheckbox, mouseButton, mousePopup, Self.separator(), input,
        ])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 8
        box.edgeInsets = NSEdgeInsets(top: 12, left: 0, bottom: 11, right: 0)
        box.translatesAutoresizingMaskIntoConstraints = false
        for view in box.arrangedSubviews {
            let margin: CGFloat = view === content ? 0 : 14
            view.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: margin).isActive = true
            view.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -margin).isActive = true
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            note.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            note.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            note.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
        ])
        let frame = NSBox()
        frame.titlePosition = .noTitle
        frame.contentViewMargins = .zero
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.contentView?.addSubview(box)

        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .withinWindow
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        let edge = NSBox()
        edge.boxType = .separator
        edge.translatesAutoresizingMaskIntoConstraints = false
        [edge, subjectPopup, frame].forEach(sidebar.addSubview)
        guard let content = frame.contentView else { return sidebar }
        NSLayoutConstraint.activate([
            edge.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            edge.widthAnchor.constraint(equalToConstant: 1),
            edge.topAnchor.constraint(equalTo: sidebar.topAnchor),
            edge.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            subjectPopup.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 14),
            subjectPopup.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 14),
            subjectPopup.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -14),
            frame.topAnchor.constraint(equalTo: subjectPopup.bottomAnchor, constant: 14),
            frame.leadingAnchor.constraint(equalTo: subjectPopup.leadingAnchor),
            frame.trailingAnchor.constraint(equalTo: subjectPopup.trailingAnchor),
            frame.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -14),
            box.topAnchor.constraint(equalTo: content.topAnchor),
            box.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            box.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        return sidebar
    }

    private static func separator() -> NSBox {
        let separator = NSBox()
        separator.boxType = .separator
        return separator
    }

    // MARK: - Listening to pads

    /// Pads are read only while the window is the key window, so buttons
    /// pressed for something else change nothing.
    override func viewDidAppear() {
        super.viewDidAppear()
        // Another screen may have changed it.
        continueCheckbox.state = continuesToNextInput ? .on : .off
        guard let window = view.window, !isWatchingWindow else { return }
        isWatchingWindow = true
        let center = notifications
        center.addObserver(self, selector: #selector(windowBecameKey), name: NSWindow.didBecomeKeyNotification, object: window)
        center.addObserver(self, selector: #selector(windowResignedKey), name: NSWindow.didResignKeyNotification, object: window)
        center.addObserver(self, selector: #selector(padsChanged), name: .GCControllerDidConnect, object: nil)
        center.addObserver(self, selector: #selector(padsChanged), name: .GCControllerDidDisconnect, object: nil)
        center.addObserver(self, selector: #selector(padsChanged), name: AVCaptureDevice.wasConnectedNotification, object: nil)
        center.addObserver(self, selector: #selector(padsChanged), name: AVCaptureDevice.wasDisconnectedNotification, object: nil)
        connections.start()
        if window.isKeyWindow { startListening() }
        refreshPads()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        notifications.removeObserver(self)
        isWatchingWindow = false
        connections.stop()
        stopListening()
    }

    @objc private func windowBecameKey() { startListening() }
    @objc private func windowResignedKey() { stopListening() }
    @objc private func padsChanged() { refreshPads() }

    private func startListening() {
        isListening = true
        monitor.start()
        watchJoysticks()
        watchGuns()
    }

    /// Reads the guns only while one is shown: their triggers cannot click
    /// anything meanwhile.
    private func watchGuns() {
        guard isListening, gunKey != nil else {
            gunMonitor.stop()
            return gunsChanged([:])
        }
        gunMonitor.start()
    }

    private func gunsChanged(_ held: [Int: Set<PadControl>]) {
        guard held != state.guns else { return }
        state.guns = held
        padChanged(state)
    }

    /// Follows wheels and joysticks while there are any.
    private func watchJoysticks() {
        joystickTask?.cancel()
        joystickTask = nil
        joysticksChanged([])
        guard isListening, connected.contains(where: \.isJoystick) else { return }
        let changes = subject.watchJoysticks()
        joystickTask = Task { [weak self] in
            for await readings in changes {
                guard let self, !Task.isCancelled else { return }
                self.joysticksChanged(readings)
            }
        }
    }

    private func gamepadsChanged(_ newState: PadState) {
        state.pressed = newState.pressed
        padChanged(state)
    }

    func joysticksChanged(_ readings: [JoystickReading]) {
        let held = tracker.update(with: readings)
        guard held != state.joysticks else { return }
        state.joysticks = held
        padChanged(state)
    }

    /// - Parameter isDown: nil for a modifier key, which only changed.
    /// Returns whether the key was taken.
    func keyChanged(_ key: KeyInput, flags: NSEvent.ModifierFlags, isDown: Bool?) -> Bool {
        guard subject.takesKeyboard, gunKey == nil, key.isBindable, isDown != true || !flags.contains(.command) else { return false }
        var held = Set(state.keys.map(\.code))
        switch isDown {
        case true?: held.insert(key.code)
        case false?: held.remove(key.code)
        case nil: ModifierKey(keyCode: key.code)?.update(&held, flags: flags.rawValue)
        }
        let wasUsed = selectedInput != nil || kind == .keyboard
        state.keys = Set(held.map(KeyInput.init))
        padChanged(state)
        return wasUsed
    }

    private func stopListening() {
        isListening = false
        mouse.stop()
        monitor.stop()
        gunMonitor.stop()
        joystickTask?.cancel()
        joystickTask = nil
        state = PadState()
        tracker = JoystickPressTracker()
        reader = PadPressReader()
        stage.pressedControlIDs = []
        select(nil)
    }

    /// Asks which pads are connected; the menu fills in when they are known.
    private func refreshPads() {
        let asked = subject
        refreshTask?.cancel()
        refreshTask = Task { [weak self, mouseLister, bluetoothNames, captureLister] in
            // Several devices often change at once.
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            let pads = await asked.listPads()
            let (mice, names) = await Task.detached { (mouseLister.mice(), bluetoothNames.names()) }.value
            let (captureDevices, isRefused) = await Task.detached {
                asked.capture.map { (captureLister.devices($0), captureLister.isRefused($0)) } ?? ([], false)
            }.value
            guard let self, !Task.isCancelled, self.subject.scope == asked.scope else { return }
            self.show(captureDevices: captureDevices, isRefused: isRefused)
            self.show(connected: pads.filter(\.isPlayable).map(\.reference), mice: mice, ownNames: names)
        }
    }

    func show(connected pads: [PadReference], mice: [ConnectedMouse] = [], ownNames: [String: String] = [:]) {
        self.ownNames = ownNames
        connectedMice = mice
        let joysticks = connected.filter(\.isJoystick)
        // Nobody could tell apart what is the same in everything.
        connected = pads.enumerated().filter { !pads[..<$0.offset].contains($0.element) }.map(\.element)
        updateControllerPopupState()
        reloadPadPopup()
        if joysticks != pads.filter(\.isJoystick) { watchJoysticks() }
    }

    /// - Parameter isRefused: macOS keeps OmniEmu from using them.
    func show(captureDevices: [ConnectedCaptureDevice], isRefused: Bool) {
        captureMenu.connected = captureDevices
        captureMenu.isRefused = isRefused
        reloadCaptureMenu()
    }

    // MARK: - Showing

    private func reloadSubject() {
        Self.fill(playerPopup, with: (1...subject.playerCount).map { String(localized: "Player \($0)") })
        reloadPlayer()
    }

    private func reloadPlayer() {
        playerPopup.selectItem(at: player - 1)
        controllerPopup.isHidden = controllerChoices.count < 2
        Self.fill(controllerPopup, with: controllerChoices.map {
            ConsoleControllerCatalog.controller(forConsoleKey: $0)?.displayName(in: region) ?? $0
        })
        controllerPopup.selectItem(at: controllerChoices.firstIndex(of: controllerKey) ?? 0)
        updateControllerPopupState()
        reloadMultitapPopup()
        reloadPadPopup()
        reloadCaptureMenu()
        watchGuns()

        let controls = controlList
        list.show(controls)
        let real = realController
        scroll.isHidden = real != nil
        note.isHidden = real == nil
        note.stringValue = real?.note ?? ""
        stage.inputIDs = real == nil ? controls.inputs.map(\.id) : []
        // Clicking the microphone opens its menu.
        if real == nil, offeredCapture == .microphone, !stage.inputIDs.contains(CaptureChoice.blowInputID) {
            stage.inputIDs.append(CaptureChoice.blowInputID)
        }
        ConsoleControllerCatalog.controller(forConsoleKey: controllerKey).map(stage.show)
        select(selectedInput.flatMap { real == nil && controls.inputs.contains($0) ? $0 : nil }, adding: isAdding)
    }

    private func reloadMultitapPopup() {
        multitapPopup.isHidden = subject.multitap == nil || player < 3 || gunKey != nil
        guard let policy = subject.multitap else { return }
        let titles: [MultitapChoice: String] = [.automatic: String(localized: "Automatic"), .on: String(localized: "On"), .off: String(localized: "Off")]
        Self.fill(multitapPopup, with: policy.choices.map { String(localized: "Multitap: \(titles[$0] ?? "")") })
        let choice = store.multitap(for: subject.scope) ?? policy.defaultChoice
        multitapPopup.selectItem(at: policy.choices.firstIndex(of: choice) ?? 0)
    }

    @objc private func multitapChosen(_ sender: NSPopUpButton) {
        guard let choices = subject.multitap?.choices, choices.indices.contains(sender.indexOfSelectedItem) else { return }
        store.setMultitap(choices[sender.indexOfSelectedItem], for: subject.scope)
    }

    /// Without a pad the emulator's own settings decide the controller too.
    /// A wheel may be taken for some controllers only, so it opens the menu
    /// before it is chosen.
    private func updateControllerPopupState() {
        let isPadControllerOpen = pad(of: player) != nil || connected.contains { pad in
            !pad.isGamepad && padControllerChoices.contains { subject.takes(pad, $0) }
        }
        controllerPopup.isEnabled = isPadControllerOpen || !gunChoices.isEmpty
        controllerPopup.autoenablesItems = false
        for (item, key) in zip(controllerPopup.itemArray, controllerChoices) {
            item.isEnabled = isPadControllerOpen || gunChoices.contains(key) || key == padControllerKey
        }
    }

    /// The menu's pads: connected ones that can be the console controller,
    /// the real one, plus the chosen one when it is away.
    private var padChoices: [PadReference] {
        // With only one keyboard there is nothing to tell apart.
        let isOneKeyboard = connected.filter { $0.keyboardID != nil }.count < 2
        let usable = connected.filter { subject.takes($0, controllerKey) && !($0.keyboardID != nil && isOneKeyboard) }
            + [subject.realControllers[controllerKey]?.reference].compactMap { $0 }
        guard let pad, !usable.contains(where: { $0.isSamePad(as: pad) }) else { return usable }
        return usable + [pad]
    }

    private static let pairingTag = -1

    /// The connected mice, plus the chosen one when it is away.
    private var mouseChoices: [ConnectedMouse] {
        guard let chosen = store.mouse(forPlayer: player), !connectedMice.contains(where: { $0.id == chosen.id }) else { return connectedMice }
        return connectedMice + [chosen]
    }

    private func reloadMousePopup() {
        let choices = mouseChoices
        mousePopup.isHidden = kind != .keyboard || choices.count < 2
        Self.fill(mousePopup, with: [String(localized: "Any Mouse")] + choices.map { mouse in
            connectedMice.contains(mouse) ? mouse.name : String(localized: "\(mouse.name) (not connected)")
        })
        let chosen = store.mouse(forPlayer: player)?.id
        mousePopup.selectItem(at: choices.firstIndex { $0.id == chosen }.map { $0 + 1 } ?? 0)
    }

    @objc private func mouseChosen(_ sender: NSPopUpButton) {
        let choices = mouseChoices, index = sender.indexOfSelectedItem - 1
        store.setMouse(choices.indices.contains(index) ? choices[index] : nil, forPlayer: player)
        reloadMousePopup()
    }

    /// The guns' ports are the camera's, too.
    private var offeredCapture: CaptureKind? { gunKey == nil ? subject.capture : nil }

    private func reloadCaptureMenu() {
        guard let kind = offeredCapture else { return list.showFooter(nil) }
        list.showFooter(captureMenu.popup, headline: kind.headline)
        captureMenu.show(kind, choice: store.captureChoice(kind))
    }

    private func captureChosen(_ choice: CaptureChoice) {
        guard let kind = offeredCapture else { return }
        store.setCaptureChoice(choice, for: kind)
        // The button that blows comes and goes.
        reloadPlayer()
    }

    private func chooseOnController(_ id: String?) {
        let input = controlList.inputs.first { $0.id == id }
        select(input)
        guard input == nil, id == CaptureChoice.blowInputID, offeredCapture == .microphone else { return }
        list.scrollToFooter()
        captureMenu.popup.performClick(nil)
    }

    /// A pad nobody renamed has the name of its model there.
    private func title(of pad: PadReference) -> String {
        guard let name = pad.serial.flatMap({ ownNames[$0] }), name != pad.name else { return pad.title }
        return name
    }

    private func reloadPadPopup() {
        reloadMousePopup()
        padPopup.isEnabled = gunKey == nil
        guard gunKey == nil else {
            let isConnected = gunMonitor.connectedSlots.contains(player)
            return Self.fill(padPopup, with: [
                isConnected ? String(localized: "Gun \(player)") : String(localized: "Gun \(player) (not found)"),
            ])
        }
        let choices = padChoices
        Self.fill(padPopup, with: [subject.takesKeyboard ? String(localized: "Automatic") : String(localized: "Emulator's own settings")] + choices.map { choice in
            connected.contains { $0.isSamePad(as: choice) } || choice == subject.realControllers[controllerKey]?.reference ? title(of: choice) : String(localized: "\(title(of: choice)) (not connected)")
        })
        padPopup.menu?.insertItem(.separator(), at: 1)
        if choices.isEmpty {
            let none = NSMenuItem(title: String(localized: "No available controllers"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            padPopup.menu?.addItem(none)
            padPopup.autoenablesItems = false
        }
        if let help = subject.pairingHelp {
            let item = NSMenuItem(title: help.menuTitle, action: nil, keyEquivalent: "")
            item.tag = Self.pairingTag
            padPopup.menu?.addItem(.separator())
            padPopup.menu?.addItem(item)
        }
        for (index, _) in choices.enumerated() { padPopup.item(at: index + 2)?.tag = index + 1 }
        let index = pad.flatMap { pad in choices.firstIndex { $0.isSamePad(as: pad) } }
        padPopup.selectItem(withTag: index.map { $0 + 1 } ?? 0)
    }

    /// Chooses an input on the controller and in the list; the next press
    /// sets it. Nil stops listening for one.
    /// - Parameter readsMouse: false where the player is likely to move the
    ///   mouse for another reason.
    func select(_ input: ConsoleInput?, adding: Bool = false, readsMouse: Bool = true) {
        selectedInput = input
        isAdding = adding && input != nil
        stage.selectedInputID = input?.id
        refreshList()
        updateMouseButton()
        readsMouse && listensToMouse ? mouse.listen(in: view.window) : mouse.stop()
        if input != nil { view.window?.makeFirstResponder(view) }
    }

    /// Whether moving the mouse sets the chosen input. Only what a stick or
    /// dial does is worth it: for a button, the way to the next target would
    /// set it by accident.
    private var listensToMouse: Bool {
        guard takesLayout, usesMouse, let selectedInput else { return false }
        return selectedInput.stickName != nil && selectedInput.direction != nil
    }

    /// The mouse is what the player has, or part of their keyboard.
    private var usesMouse: Bool { pad?.isMouse == true || kind == .keyboard }

    /// Buttons of the mouse also work the window, so they are read only after a
    /// click here, and so is everything where moving it does nothing.
    private func updateMouseButton() {
        mouseButton.isHidden = !usesMouse && (!subject.takesKeyboard || gunKey != nil)
        mouseButton.isEnabled = takesLayout && selectedInput != nil
        mouseButton.title = !takesLayout ? String(localized: "Set by the emulator")
            : selectedInput == nil ? String(localized: "Choose an input to set") : String(localized: "Click, then move or press")
    }

    @objc private func captureMouse(_ sender: NSButton) {
        guard selectedInput != nil else { return }
        mouseButton.title = String(localized: "Move or press the mouse…")
        mouse.start(in: view.window)
    }

    private func mouseEnded(_ input: MouseInput?) {
        updateMouseButton()
        // Beside a keyboard, the mouse is part of it.
        if let input { take(PadPress(kind: subject.takesKeyboard ? .keyboard : .mouse, input: .mouse(input))) }
    }

    /// Choosing the chosen input again lets go of it.
    func toggle(_ input: ConsoleInput) {
        select(input == selectedInput ? nil : input)
    }

    private func refreshList() {
        let editor = editor
        let kind = kind
        list.update(selected: selectedInput, scrollsToChoice: !accessibility.isVoiceOverRunning) { input in
            guard let editor, let kind else { return .init() }
            return .init(
                text: editor.controls(for: input).map { self.label(of: $0, on: kind) }.joined(separator: ", "),
                isChanged: editor.isChanged(input)
            )
        }
    }

    private func label(of input: PadInput, on kind: PadKind) -> String {
        if case .key(let key) = input { return keyNames.name(of: key) }
        return kind.label(for: input)
    }

    // MARK: - Binding

    /// One choice for every screen that sets controls.
    private var continuesToNextInput: Bool { defaults.bool(forKey: DefaultsKey.continues) }

    @objc private func continuesChanged(_ sender: NSButton) {
        defaults.set(sender.state == .on, forKey: DefaultsKey.continues)
        // The keyboard goes on setting the chosen input.
        if selectedInput != nil { view.window?.makeFirstResponder(view) }
    }

    private func padChanged(_ state: PadState) {
        showPressed(state)
        if let press = reader.read(state) { take(press) }
    }

    /// Gives the chosen input what was pressed for it.
    private func take(_ press: PadPress) {
        guard let input = selectedInput, let owner = claimPlayer(for: press.kind) else { return }
        if owner != player { choosePlayer(owner, keepingSelection: true) }
        // The other player's console controller may lack the input.
        guard selectedInput == input else { return }
        guard !isAdding else {
            edit { $0.add(press.input, to: input) }
            return select(nil)
        }
        var assigned: [ConsoleInput] = []
        edit { assigned = $0.assign(press.input, to: input) }
        // Moving on by itself would confuse VoiceOver.
        let next = accessibility.isVoiceOverRunning ? input
            : continuesToNextInput ? controlList.input(after: assigned) : nil
        select(next, readsMouse: press.input.isMouseMotion && next?.controlID == input.controlID && next != input)
    }

    /// The player whose pad was pressed. A pad nobody uses goes to the
    /// shown player if they have none, else to the first without one.
    /// Presses only tell kinds of pads apart, so the shown player comes
    /// first when several have the same kind.
    /// A gun is always the same player's, and only guns work a gun.
    private func claimPlayer(for kind: PadKind) -> Int? {
        if case .gun(let slot) = kind { return gunKey == nil ? nil : slot }
        guard gunKey == nil else { return nil }
        let players = [player] + (1...subject.playerCount).filter { $0 != player }
        if let owner = players.first(where: { pad(of: $0)?.kind == kind }) { return owner }
        // Whoever is shown wants to play with the keyboard now, whatever
        // pad they have.
        guard let free = kind == .keyboard ? player : players.first(where: { chosenPad(of: $0) == nil }),
              let pressed = connected.first(where: { $0.kind == kind }) else { return nil }
        let key = padControllerKey(of: free)
        guard subject.takes(pressed, key) else { return nil }
        store.setPad(pressed, forPlayer: free, playing: key)
        reloadPlayer()
        return free
    }

    private func showPressed(_ state: PadState) {
        let pressed = kind.map(state.pressed) ?? []
        let editor = editor
        stage.pressedControlIDs = Set(pressed.flatMap { editor?.inputs(workedBy: $0) ?? [] }.map(\.controlID))
    }

    /// False when there is nothing to clear.
    private func clearSelected() -> Bool {
        guard let selectedInput else { return false }
        edit { $0.clear(selectedInput) }
        refreshList()
        return true
    }

    /// Goes back to the defaults, or for a game to its system's layout
    /// and controller.
    func restore() {
        edit { $0.restore() }
        if gunKey == nil, case .game = subject.scope {
            store.setControllerKey(
                store.inheritedControllerKey(by: subject.scope, player: player), for: subject.scope, player: player
            )
            edit { $0.restore() }
        }
        selectedInput = nil
        reloadPlayer()
    }

    // MARK: - Choices

    func choose(_ reference: PadReference?) {
        store.setPad(reference, forPlayer: player, playing: controllerKey)
        reloadPlayer()
    }

    /// - Parameter key: a console controller or a light gun.
    func chooseController(_ key: String) {
        chosenGun = subject.guns.contains(key) ? key : nil
        if chosenGun == nil { store.setControllerKey(key, for: subject.scope, player: player) }
        reloadPlayer()
    }

    func choosePlayer(_ newPlayer: Int, keepingSelection: Bool = false) {
        player = Self.clamp(newPlayer, to: subject)
        defaults.set(player, forKey: DefaultsKey.player)
        if !keepingSelection { selectedInput = nil }
        reloadPlayer()
    }

    @objc private func subjectChosen(_ sender: NSPopUpButton) {
        guard subjects.indices.contains(sender.indexOfSelectedItem) else { return }
        subject = subjects[sender.indexOfSelectedItem]
        defaults.set(subject.scope.consoleKey, forKey: DefaultsKey.console)
        player = Self.clamp(player, to: subject)
        chosenGun = subject.firstGun
        selectedInput = nil
        reloadSubject()
        refreshPads()
    }

    @objc private func playerChosen(_ sender: NSPopUpButton) {
        choosePlayer(sender.indexOfSelectedItem + 1)
    }

    @objc private func controllerChosen(_ sender: NSPopUpButton) {
        guard controllerChoices.indices.contains(sender.indexOfSelectedItem) else { return }
        chooseController(controllerChoices[sender.indexOfSelectedItem])
    }

    @objc private func padChosen(_ sender: NSPopUpButton) {
        if sender.selectedTag() == Self.pairingTag {
            reloadPadPopup()
            showPairingHelp()
            return
        }
        let index = sender.selectedTag() - 1
        choose(padChoices.indices.contains(index) ? padChoices[index] : nil)
    }

    private func showPairingHelp() {
        guard let help = subject.pairingHelp, let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = help.title
        alert.informativeText = help.steps
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: help.linkTitle)
        alert.beginSheetModal(for: window) { [links] response in
            if response == .alertSecondButtonReturn { links.open(help.link) }
        }
    }

    // MARK: - Context menu

    private func menu(for input: ConsoleInput) -> NSMenu? {
        guard editor != nil, takesLayout else { return nil }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = input
            menu.addItem(item)
        }
        add(String(localized: "Add Another Button"), #selector(addAnother(_:)))
        add(String(localized: "Clear"), #selector(clearFromMenu(_:)))
        menu.addItem(.separator())
        if case .game = subject.scope {
            add(String(localized: "Use System Layout"), #selector(restoreFromMenu(_:)))
        } else {
            add(String(localized: "Restore All Defaults"), #selector(restoreFromMenu(_:)))
        }
        return menu
    }

    @objc private func addAnother(_ sender: NSMenuItem) {
        select(sender.representedObject as? ConsoleInput, adding: true)
    }

    @objc private func clearFromMenu(_ sender: NSMenuItem) {
        guard let input = sender.representedObject as? ConsoleInput else { return }
        edit { $0.clear(input) }
        refreshList()
    }

    @objc private func restoreFromMenu(_ sender: NSMenuItem) { restore() }
}

/// Takes the pane's Esc key and the clicks nothing else wants.
@MainActor
private final class ControlsPaneView: NSView {
    /// Returns whether the key was used.
    var onEscape: (() -> Bool)?
    var onBackgroundClick: (() -> Void)?
    /// Takes a key, the modifiers held and whether it went down; returns
    /// whether the key was used.
    var onKey: ((KeyInput, NSEvent.ModifierFlags, Bool?) -> Bool)?

    private static let escape: UInt16 = 53

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Self.escape, onEscape?() == true { return }
        if report(event, isDown: true) { return }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if !report(event, isDown: false) { super.keyUp(with: event) }
    }

    override func flagsChanged(with event: NSEvent) {
        if !report(event, isDown: nil) { super.flagsChanged(with: event) }
    }

    private func report(_ event: NSEvent, isDown: Bool?) -> Bool {
        onKey?(KeyInput(code: Int(event.keyCode)), event.modifierFlags, isDown) ?? false
    }

    override func mouseDown(with event: NSEvent) {
        onBackgroundClick?()
    }
}
