import AppKit

/// Sheet that sets which pad each player uses and what its buttons do on a
/// console's controller: pick something on the console's controller, then
/// press the button on the pad that should do it, or click it on the pad's
/// model. Nothing is saved until Save.
@MainActor
final class PadLayoutSheetController: NSViewController {
    /// What is being edited, and where it comes from and goes.
    struct Subject {
        let scope: PadLayoutScope
        let title: String
        let playerCount: Int
    }

    private struct EditorKey: Hashable {
        let player: Int
        let controllerKey: String
        let family: PadFamily
    }

    private let subject: Subject
    private let store: PadLayoutStore
    private let monitor: PadPressMonitor
    private let listPads: @Sendable () async -> [ConnectedPad]
    private let onSave: () -> Void

    // MARK: Draft

    private var chosenPads: [Int: PadReference]
    /// Each player's console controller, by `ConsoleControllerCatalog` key.
    private var controllerKeys: [Int: String]
    private var editors: [EditorKey: PadLayoutEditor] = [:]
    private var connected: [PadReference] = []
    private(set) var player = 1
    private(set) var selectedInput: ConsoleInput?
    /// What the next press binds: replace, add, or nothing.
    private var capture: Capture?
    private var previouslyPressed: Set<PadControl> = []

    private enum Capture { case replacing, adding }

    // MARK: Views

    private let playerControl = NSSegmentedControl()
    private let padPopup = NSPopUpButton()
    /// Shown for consoles that came with more than one controller.
    private let controllerPopup = NSPopUpButton()
    private let consoleHolder = NSView()
    private let consoleCaption = NSTextField(labelWithString: "")
    private var consoleView: ControllerModelView?
    private var consoleViewKey: String?
    private let padHolder = NSView()
    private let padCaption = NSTextField(labelWithString: "")
    private var padView: ControllerModelView?
    private var padViewFamily: PadFamily?
    private let table = NSTableView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let addButton = NSButton()
    private let clearButton = NSButton()
    private let restoreButton = NSButton()

    init(
        subject: Subject,
        store: PadLayoutStore,
        monitor: PadPressMonitor = PadPressMonitorImpl(),
        listPads: @escaping @Sendable () async -> [ConnectedPad],
        onSave: @escaping () -> Void = {}
    ) {
        self.subject = subject
        self.store = store
        self.monitor = monitor
        self.listPads = listPads
        self.onSave = onSave
        chosenPads = (1...subject.playerCount).reduce(into: [:]) { $0[$1] = store.pad(forPlayer: $1) }
        controllerKeys = (1...subject.playerCount).reduce(into: [:]) {
            $0[$1] = store.controllerKey(for: subject.scope, player: $1)
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Current player

    private var pad: PadReference? { chosenPads[player] }

    private var controllerKey: String { controllerKeys[player] ?? subject.scope.consoleKey }
    private var controllerChoices: [String] {
        ConsoleControllerCatalog.controllerKeys(forConsoleKey: subject.scope.consoleKey)
    }

    private static func name(ofController key: String) -> String {
        ConsoleControllerCatalog.controller(forConsoleKey: key)?.displayName ?? key
    }

    var editor: PadLayoutEditor? {
        get {
            guard let pad else { return nil }
            let key = EditorKey(player: player, controllerKey: controllerKey, family: pad.family)
            let scope = subject.scope.playedWith(controllerKey)
            return editors[key] ?? PadLayoutEditor(
                inputs: ConsoleInputCatalog.inputs(forConsoleKey: controllerKey),
                inherited: store.inherited(by: scope, player: player, family: pad.family),
                bindings: store.bindings(for: scope, player: player, family: pad.family)
            )
        }
        set {
            guard let pad, let newValue else { return }
            editors[EditorKey(player: player, controllerKey: controllerKey, family: pad.family)] = newValue
        }
    }

    // MARK: - View

    override func loadView() {
        let heading = NSTextField(labelWithString: subject.title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)

        playerControl.segmentCount = subject.playerCount
        for index in 0..<subject.playerCount { playerControl.setLabel("Player \(index + 1)", forSegment: index) }
        playerControl.selectedSegment = 0
        playerControl.target = self
        playerControl.action = #selector(playerChosen(_:))
        padPopup.target = self
        padPopup.action = #selector(padChosen(_:))
        padPopup.setAccessibilityLabel("Pad this player uses")
        controllerPopup.addItems(withTitles: controllerChoices.map(Self.name(ofController:)))
        controllerPopup.target = self
        controllerPopup.action = #selector(controllerChosen(_:))
        controllerPopup.setAccessibilityLabel("Console controller this player has")
        let top = NSStackView(views: [playerControl, NSTextField(labelWithString: "uses"), padPopup])
        if controllerChoices.count > 1 {
            top.addArrangedSubview(NSTextField(labelWithString: "as"))
            top.addArrangedSubview(controllerPopup)
        }
        top.spacing = 8

        let models = NSStackView(views: [
            Self.column(consoleCaption, consoleHolder),
            Self.column(padCaption, padHolder),
        ])
        models.distribution = .fillEqually
        models.spacing = 12

        buildTable()
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        statusLabel.font = .systemFont(ofSize: 12)
        configure(addButton, "Add Another Button", #selector(addAnother(_:)))
        configure(clearButton, "Clear", #selector(clearBinding(_:)))
        configure(restoreButton, restoreTitle, #selector(restore(_:)))
        let edit = NSStackView(views: [addButton, clearButton, restoreButton])
        edit.spacing = 8

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let save = NSButton(title: "Save", target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"
        let bottom = NSStackView()
        bottom.setViews([edit], in: .leading)
        bottom.setViews([cancel, save], in: .trailing)

        let stack = NSStackView(views: [heading, top, models, statusLabel, scroll, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 860),
            consoleHolder.heightAnchor.constraint(equalToConstant: 270),
            padHolder.heightAnchor.constraint(equalToConstant: 270),
            scroll.heightAnchor.constraint(equalToConstant: 200),
        ] + [models, statusLabel, scroll, bottom].map {
            $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36)
        })
        view = container
        monitor.onChange = { [weak self] in self?.padChanged($0) }
        reloadPadPopup()
        reloadPlayer()
        refreshPads()
    }

    private var restoreTitle: String {
        if case .game = subject.scope { return "Use System Layout" }
        return "Restore Defaults"
    }

    private static func column(_ caption: NSTextField, _ content: NSView) -> NSView {
        caption.font = .systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        let column = NSStackView(views: [caption, content])
        column.orientation = .vertical
        column.spacing = 4
        content.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        return column
    }

    private func configure(_ button: NSButton, _ title: String, _ action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    private func buildTable() {
        for (id, title, width) in [("input", "", 330.0), ("pad", "Pad", 420.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Button assignments")
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        monitor.start()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        monitor.stop()
    }

    // MARK: - Pads

    /// Asks which pads are connected; the menu fills in when they are known.
    private func refreshPads() {
        Task { [weak self, listPads] in
            let pads = await listPads()
            self?.show(connected: pads.filter { $0.isGamepad && !$0.isGun }.map(\.reference))
        }
    }

    func show(connected pads: [PadReference]) {
        connected = pads
        reloadPadPopup()
        refreshStatus()
    }

    /// The menu's pads: connected ones, plus the chosen one when it is not.
    private var padChoices: [PadReference] {
        guard let pad, !connected.contains(where: { $0.isSamePad(as: pad) }) else { return connected }
        return connected + [pad]
    }

    private func reloadPadPopup() {
        padPopup.removeAllItems()
        padPopup.addItem(withTitle: "No pad (the emulator's own settings)")
        for choice in padChoices {
            let isConnected = connected.contains { $0.isSamePad(as: choice) }
            // Two pads of one kind need separate menu items, so the menu
            // is filled directly: addItem(withTitle:) merges equal titles.
            padPopup.menu?.addItem(NSMenuItem(
                title: isConnected ? choice.name : "\(choice.name) (not connected)", action: nil, keyEquivalent: ""
            ))
        }
        let index = pad.flatMap { pad in padChoices.firstIndex { $0.isSamePad(as: pad) } }
        padPopup.selectItem(at: index.map { $0 + 1 } ?? 0)
    }

    func choose(_ reference: PadReference?) {
        if let reference, reference.serial != nil {
            for (other, pad) in chosenPads where other != player && pad.isSamePad(as: reference) {
                chosenPads[other] = nil
            }
        }
        chosenPads[player] = reference
        reloadPadPopup()
        reloadPlayer()
    }

    // MARK: - Showing a player

    private func reloadPlayer() {
        capture = nil
        previouslyPressed = []
        // Without a pad the emulator's own settings decide this too.
        controllerPopup.isEnabled = pad != nil
        controllerPopup.selectItem(at: controllerChoices.firstIndex(of: controllerKey) ?? 0)
        showConsoleModel()
        showPadModel()
        table.reloadData()
        select(editor?.inputs.first { $0 == selectedInput }, capturing: false)
    }

    func chooseController(_ key: String) {
        controllerKeys[player] = key
        reloadPlayer()
    }

    private func showConsoleModel() {
        guard consoleViewKey != controllerKey,
              let descriptor = ConsoleControllerCatalog.controller(forConsoleKey: controllerKey) else { return }
        consoleViewKey = controllerKey
        consoleCaption.stringValue = descriptor.displayName
        table.tableColumns.first?.title = descriptor.displayName
        table.headerView?.needsDisplay = true
        consoleView?.removeFromSuperview()
        consoleView = Self.fill(consoleHolder, with: descriptor) { [weak self] in self?.consoleControlClicked($0) }
    }

    private static func fill(
        _ holder: NSView, with descriptor: ControllerModelDescriptor, onSelect: @escaping (String) -> Void
    ) -> ControllerModelView {
        let model = ControllerModelView(descriptor: descriptor)
        model.onSelect = onSelect
        holder.addSubview(model)
        NSLayoutConstraint.activate([
            model.topAnchor.constraint(equalTo: holder.topAnchor),
            model.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            model.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            model.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
        ])
        return model
    }

    private func showPadModel() {
        padCaption.stringValue = pad.map(\.name) ?? "No pad chosen"
        guard padViewFamily != pad?.family else { return }
        padView?.removeFromSuperview()
        padView = nil
        padViewFamily = pad?.family
        guard let pad else { return }
        padView = Self.fill(padHolder, with: pad.family.model) { [weak self] in self?.padControlClicked($0) }
    }

    /// Selects an input everywhere it shows, and waits for a press.
    func select(_ input: ConsoleInput?, capturing: Bool = true) {
        selectedInput = input
        capture = capturing && input != nil && pad != nil ? .replacing : nil
        consoleView?.selectedControlID = input?.controlID
        let first = input.flatMap { editor?.controls(for: $0).first }
        padView?.selectedControlID = first.flatMap { pad?.family.model.control(forInputID: $0.rawValue)?.id }
        if let row = input.flatMap({ input in editor?.inputs.firstIndex(of: input) }) {
            if table.selectedRow != row { table.selectRowIndexes([row], byExtendingSelection: false) }
            table.scrollRowToVisible(row)
        } else if table.selectedRow >= 0 {
            table.deselectAll(nil)
        }
        refreshStatus()
    }

    private func refreshStatus() {
        let hasInput = selectedInput != nil && pad != nil
        addButton.isEnabled = hasInput
        clearButton.isEnabled = hasInput
        restoreButton.isEnabled = pad != nil
        statusLabel.stringValue = statusText
    }

    private var statusText: String {
        guard let pad else {
            return connected.isEmpty
                ? "Connect a pad, then choose it for Player \(player)."
                : "Choose the pad Player \(player) uses."
        }
        guard let input = selectedInput else {
            return "Click a button on the \(Self.name(ofController: controllerKey)). Buttons you press on the pad light up on both."
        }
        switch capture {
        case .replacing: return "\(input.label): press a button on the \(pad.name), or click it on the model."
        case .adding: return "\(input.label): press another button that should also do this."
        case nil: return "\(input.label): \(description(of: input))"
        }
    }

    private func description(of input: ConsoleInput) -> String {
        guard let editor, let pad else { return "" }
        let labels = editor.controls(for: input).map(pad.family.label)
        return labels.isEmpty ? "Nothing" : labels.joined(separator: " or ")
    }

    // MARK: - Binding

    private func bind(_ control: PadControl) {
        guard let input = selectedInput, let capture else { return }
        editor?.bind(control, to: input, adding: capture == .adding)
        table.reloadData()
        // Released until the user picks again, so trying the new button
        // does not rebind anything.
        select(input, capturing: false)
    }

    private func padChanged(_ state: PadState) {
        guard let pad, let editor else { return }
        let pressed = state.pressed[pad.family] ?? []
        padView?.pressedControlIDs = Set(pressed.compactMap { pad.family.model.control(forInputID: $0.rawValue)?.id })
        consoleView?.pressedControlIDs = Set(pressed.flatMap(editor.inputs(workedBy:)).map(\.controlID))
        let fresh = pressed.subtracting(previouslyPressed)
        previouslyPressed = pressed
        if capture != nil, let control = PadControl.allCases.first(where: fresh.contains) {
            bind(control)
        }
    }

    private func consoleControlClicked(_ id: String) {
        guard let consoleView else { return }
        let inputs = editor?.inputs.filter { $0.controlID == id } ?? []
        choose(from: inputs.map { ($0.label, $0) }, over: consoleView) { [weak self] in self?.select($0) }
    }

    private func padControlClicked(_ id: String) {
        guard capture != nil, let control = pad?.family.model.control(id: id) else { return }
        let options = control.inputs.compactMap { input in PadControl(rawValue: input.id).map { (input.label, $0) } }
        guard let padView else { return }
        choose(from: options, over: padView) { [weak self] in self?.bind($0) }
    }

    /// Picks at once when there is one option; a stick has several and
    /// asks which direction.
    private func choose<Value>(from options: [(String, Value)], over source: NSView, then act: @escaping (Value) -> Void) {
        guard options.count > 1 else {
            options.first.map { act($0.1) }
            return
        }
        let menu = NSMenu()
        let picker = MenuPicker { act(options[$0].1) }
        for (index, option) in options.enumerated() {
            let item = NSMenuItem(title: option.0, action: #selector(MenuPicker.pick(_:)), keyEquivalent: "")
            item.target = picker
            item.tag = index
            menu.addItem(item)
        }
        let mouse = source.window?.mouseLocationOutsideOfEventStream ?? .zero
        // Returns once the menu has closed, so `picker` outlives it.
        withExtendedLifetime(picker) {
            _ = menu.popUp(positioning: nil, at: source.convert(mouse, from: nil), in: source)
        }
    }

    private final class MenuPicker: NSObject {
        private let onPick: (Int) -> Void
        init(onPick: @escaping (Int) -> Void) { self.onPick = onPick }
        @objc func pick(_ sender: NSMenuItem) { onPick(sender.tag) }
    }

    // MARK: - Actions

    @objc private func playerChosen(_ sender: NSSegmentedControl) {
        player = sender.selectedSegment + 1
        reloadPadPopup()
        reloadPlayer()
    }

    @objc private func padChosen(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem - 1
        choose(padChoices.indices.contains(index) ? padChoices[index] : nil)
    }

    @objc private func controllerChosen(_ sender: NSPopUpButton) {
        guard controllerChoices.indices.contains(sender.indexOfSelectedItem) else { return }
        chooseController(controllerChoices[sender.indexOfSelectedItem])
    }

    @objc private func addAnother(_ sender: Any?) {
        capture = .adding
        refreshStatus()
    }

    @objc private func clearBinding(_ sender: Any?) {
        guard let input = selectedInput else { return }
        editor?.clear(input)
        table.reloadData()
        select(input, capturing: false)
    }

    /// A game goes back to its system's controller as well as its layout.
    @objc func restore(_ sender: Any?) {
        editor?.restore()
        if case .game = subject.scope {
            controllerKeys[player] = store.inheritedControllerKey(by: subject.scope, player: player)
            editor?.restore()
        }
        reloadPlayer()
    }

    @objc func save(_ sender: Any?) {
        for player in 1...subject.playerCount {
            let pad = chosenPads[player]
            if pad != store.pad(forPlayer: player) { store.setPad(pad, forPlayer: player) }
            controllerKeys[player].map { store.setControllerKey($0, for: subject.scope, player: player) }
        }
        for (key, editor) in editors {
            store.setBindings(
                editor.bindings, for: subject.scope.playedWith(key.controllerKey), player: key.player, family: key.family
            )
        }
        onSave()
        close()
    }

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    private func close() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}

extension PadLayoutSheetController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        editor?.inputs.count ?? 0
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let editor, editor.inputs.indices.contains(row) else { return nil }
        let input = editor.inputs[row]
        let isInputColumn = tableColumn?.identifier.rawValue == "input"
        let label = NSTextField(labelWithString: isInputColumn ? input.label : description(of: input))
        if !isInputColumn, editor.isChanged(input) { label.font = .boldSystemFont(ofSize: NSFont.systemFontSize) }
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard let editor, editor.inputs.indices.contains(row), editor.inputs[row] != selectedInput else { return }
        select(editor.inputs[row])
    }
}
