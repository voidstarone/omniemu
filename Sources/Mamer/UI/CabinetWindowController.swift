import AppKit

/// Full-screen cabinet window. Frames a library grid inside a drawn arcade
/// cabinet bezel, hides the system cursor, and renders one crosshair per
/// physical pointer device. Gun triggers launch whatever game the cursor
/// is over.
@MainActor
final class CabinetWindowController: NSWindowController, NSWindowDelegate {
    private let library: GameLibrary
    private let favorites: FavoriteStore
    private let artworkLoader: ArtworkImageLoader
    private let launchService: GameLaunchService
    private let cursors: MultiCursorController
    private let screenIndex: Int
    /// MAME directory whose generated fallback bezel frames the cabinet UI.
    private let mameDirectory: URL?
    /// Per-gun on-screen axis bounds captured by the calibration tool,
    /// keyed by gun slot (1/2). Gun raw values only span part of the
    /// virtual range (the camera sees more than a 16:9 screen), so
    /// crosshair positions are remapped through these bounds. Updated by
    /// the app delegate when preferences apply.
    var gunCalibration: [Int: GunCalibrationConfig]?
    /// Toggles the manual Sinden border override and returns the new state,
    /// or nil when no border controller is available (no MAME). The app
    /// delegate owns persistence.
    private let manualSindenBorderToggle: () -> Bool?

    private var bezel: CabinetBezelView!
    private var libraryVC: CabinetLibraryViewController!
    private var overlay: CursorOverlayView!
    private var pollTimer: Timer?
    /// App-level monitor that intercepts Escape before AppKit's full-screen
    /// handling can consume the first press.
    private var escapeMonitor: Any?
    /// True once exit() started; the full-screen exit transition is async,
    /// so repeated Esc presses must not toggle full-screen again.
    private var isExiting = false
    private let gamepad = GamepadController()
    /// Virtual-HID mode: excludes the daemon-seized real guns from
    /// gamepad navigation candidates.
    private let gunDaemonEnabled: Bool
    private var inputRouter = CabinetInputRouter()
    private var cursorChangeToken: UUID?
    private var cursorTriggerToken: UUID?
    private var bezelLoadTask: Task<Void, Never>?
    private var marqueeRestoreTask: Task<Void, Never>?
    /// Position and time of the last accepted gun trigger, used to coalesce
    /// the duplicate triggers a single gun press produces (see
    /// `handleGunTrigger`).
    private var lastTrigger: (point: NSPoint, time: TimeInterval)?
    /// Position and time of the last docked-gun press, coalescing the OS
    /// click plus gun trigger a single press produces.
    private var lastGunPress: (point: NSPoint, time: TimeInterval)?
    /// Currently mounted bezel panel; P swaps it.
    private var panelKind: CabinetPanelKind = .controls
    /// Duplicate triggers from one physical press land within this window
    /// and within `triggerCoalesceRadius` points of each other.
    private static let triggerCoalesceWindow: TimeInterval = 0.12
    private static let triggerCoalesceRadius: CGFloat = 24
    var onExit: (() -> Void)?

    init(
        library: GameLibrary,
        favorites: FavoriteStore,
        artworkLoader: ArtworkImageLoader,
        launchService: GameLaunchService,
        cursors: MultiCursorController,
        screenIndex: Int,
        mameDirectory: URL? = nil,
        manualSindenBorderToggle: @escaping () -> Bool? = { nil },
        gunDaemonEnabled: Bool = false,
        gunCalibration: [Int: GunCalibrationConfig]? = nil
    ) {
        self.library = library
        self.favorites = favorites
        self.artworkLoader = artworkLoader
        self.launchService = launchService
        self.cursors = cursors
        self.screenIndex = screenIndex
        self.mameDirectory = mameDirectory
        self.manualSindenBorderToggle = manualSindenBorderToggle
        self.gunDaemonEnabled = gunDaemonEnabled
        self.gunCalibration = gunCalibration

        let screen = NSScreen.screens.indices.contains(screenIndex) ? NSScreen.screens[screenIndex] : (NSScreen.main ?? NSScreen.screens[0])
        let window = CabinetWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .normal
        window.backgroundColor = .black
        // A real full-screen Space: hides the dock and menu bar and gives
        // cabinet mode its own Space to swipe into, instead of a borderless
        // window floating over the desktop.
        window.collectionBehavior = [.fullScreenPrimary, .canJoinAllSpaces]
        // mouseMoved events are only delivered to windows that accept them;
        // MultiCursorController's local monitor uses them to track the
        // system cursor in cabinet mode.
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        window.delegate = self
        window.onSwitchPanel = { [weak self] in
            self?.switchPanel()
        }

        buildContent()
        window.onEscape = { [weak self] in self?.exit() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func buildContent() {
        bezel = CabinetBezelView(frame: (window?.contentView?.bounds ?? .zero))
        bezel.autoresizingMask = [.width, .height]

        libraryVC = CabinetLibraryViewController(library: library, favorites: favorites, artworkLoader: artworkLoader)
        libraryVC.onSelectionChange = { [weak self] game in
            self?.bezel.marqueeText = game?.title ?? ""
        }
        libraryVC.onLaunch = { [weak self] game, _ in
            // Cabinet launches always run with gun config.
            self?.launch(game)
        }
        libraryVC.onToggleSindenBorder = { [weak self] in
            self?.toggleSindenBorder()
        }
        libraryVC.onSwitchPanel = { [weak self] in
            self?.switchPanel()
        }

        overlay = CursorOverlayView(frame: bezel.bounds)
        overlay.autoresizingMask = [.width, .height]

        bezel.addSubview(libraryVC.view)
        bezel.addSubview(overlay)

        // Painted panel controls behave like their physical equivalents:
        // the d-pad like a gamepad d-pad, the arrows like grid page scroll.
        bezel.onPanelControl = { [weak self] control in
            self?.handlePanelControl(control)
        }
        bezel.onSelectorPress = { [weak self] choice, point in
            self?.handleSelectorPress(choice, at: point)
        }
        bezel.panelKind = panelKind

        // Pin the grid to the tube area. Proportional constraints track the
        // bezel frame, so no manual frame juggling on resize; the grid's
        // own constraints then solve inside the pinned size. AppKit solves
        // vertical equations in a y-down space, so the visually-top edge
        // measures from the bezel's bottom attribute.
        let content = libraryVC.view
        let sideFraction = CabinetBezelView.sideFraction
        let marqueeFraction = CabinetBezelView.marqueeFraction
        let panelFraction = CabinetBezelView.panelFraction
        NSLayoutConstraint.activate([
            NSLayoutConstraint(item: content, attribute: .leading, relatedBy: .equal, toItem: bezel, attribute: .trailing, multiplier: sideFraction, constant: 0),
            NSLayoutConstraint(item: content, attribute: .trailing, relatedBy: .equal, toItem: bezel, attribute: .trailing, multiplier: 1 - sideFraction, constant: 0),
            NSLayoutConstraint(item: content, attribute: .top, relatedBy: .equal, toItem: bezel, attribute: .bottom, multiplier: marqueeFraction, constant: 0),
            NSLayoutConstraint(item: content, attribute: .bottom, relatedBy: .equal, toItem: bezel, attribute: .bottom, multiplier: 1 - panelFraction, constant: 0),
        ])

        window?.contentView = bezel
    }

    // MARK: - Show / hide

    func toggle() {
        NSLog("Mamer cabinet toggle: visible=%@", window?.isVisible == true ? "yes" : "no")
        if window?.isVisible == true {
            exit()
        } else {
            enter()
        }
    }

    var isActive: Bool { window?.isVisible == true }

    private func enter() {
        guard let window else { return }
        NSLog("Mamer cabinet enter")
        isExiting = false
        // Frame the cabinet UI with the same bezel MAME renders in-game.
        // Rendering the 2560x1440 PNG happens off the main thread.
        if let mameDirectory, bezel.bezelImage == nil {
            loadBezelImageIfNeeded(mameDirectory)
        }
        bezel.marqueeText = libraryVC.selectedGame?.title ?? ""
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        // Move into a dedicated full-screen Space; covers dock and menu bar.
        if !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()

        libraryVC.focusGrid()
        // Presses that happened while no cabinet consumer was polling
        // (the click that toggled cabinet mode, a gun pull in desktop mode)
        // stay armed otherwise and launch a game on the first poll.
        cursors.clearArmedTriggers()
        subscribeToCursors()
        cursors.systemCursorWindow = window
        cursors.refreshSystemCursor()
        overlay.cursorStates = cursors.cursors.map { calibrated($0) }
        for state in cursors.cursors {
            NSLog("Mamer cabinet cursor: id=%@ name=%@ x=%.4f y=%.4f",
                  String(state.id), state.name, state.x, state.y)
        }
        NSLog("Mamer cabinet geometry: overlay=(%.0f, %.0f) bezel=(%.0f, %.0f) window=%@",
              overlay.bounds.width, overlay.bounds.height,
              bezel.bounds.width, bezel.bounds.height,
              NSStringFromRect(window.frame))

        gamepad.setRealGunsExcluded(gunDaemonEnabled)
        gamepad.start()

        // AppKit consumes the first Escape in a full-screen Space (it exits
        // full-screen before the event reaches the window's responder
        // chain), so intercept Esc at the event-monitor level: one press
        // exits cabinet mode instead of two.
        if escapeMonitor == nil {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { // Escape
                    self?.exit()
                    return nil
                }
                return event
            }
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollInput() }
        }
    }

    private func exit() {
        // Idempotent: the full-screen exit transition is async, so a held
        // or repeated Escape must not toggle full-screen again mid-exit.
        guard !isExiting, window?.isVisible == true else { return }
        isExiting = true
        NSLog("Mamer cabinet exit: fullscreen=%@", window?.styleMask.contains(.fullScreen) == true ? "yes" : "no")
        // Leave the filter strip behind too: on re-entry A must launch the
        // highlighted game, not activate a still-focused chip.
        libraryVC.exitFilterMode()
        NSCursor.unhide()
        removeCursorObservers()
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        pollTimer?.invalidate()
        pollTimer = nil
        gamepad.stop()
        inputRouter.resetDpad()
        cursors.systemCursorWindow = nil
        // Leave the full-screen Space before hiding. Ordering out first
        // gets undone by AppKit mid-transition and the window reappears,
        // which forced a second Escape. Hide in windowDidExitFullScreen
        // once the Space transition finishes.
        if window?.styleMask.contains(.fullScreen) == true {
            window?.toggleFullScreen(nil)
        } else {
            finishExit()
        }
    }

    /// Orders the cabinet window out and hands control back once the
    /// full-screen Space is left.
    private func finishExit() {
        window?.orderOut(nil)
        onExit?()
    }

    // MARK: - NSWindowDelegate

    @objc func windowDidExitFullScreen(_ notification: Notification) {
        if isExiting {
            finishExit()
        }
    }

    /// Guard against Escape arriving while the entry transition is still
    /// running: the window would otherwise land in an empty Space.
    @objc func windowDidEnterFullScreen(_ notification: Notification) {
        if isExiting {
            window?.toggleFullScreen(nil)
        }
    }

    private func subscribeToCursors() {
        guard cursorChangeToken == nil, cursorTriggerToken == nil else { return }
        cursorChangeToken = cursors.addChangeObserver { [weak self] in
            self?.overlay?.needsDisplay = true
        }
        cursorTriggerToken = cursors.addTriggerObserver { [weak self] cursor in
            self?.handleGunTrigger(cursor)
        }
    }

    private func removeCursorObservers() {
        if let cursorChangeToken {
            cursors.removeChangeObserver(cursorChangeToken)
            self.cursorChangeToken = nil
        }
        if let cursorTriggerToken {
            cursors.removeTriggerObserver(cursorTriggerToken)
            self.cursorTriggerToken = nil
        }
    }

    private func pollInput() {
        // Absolute-mouse guns re-reveal the OS cursor with every report;
        // re-assert the hide each tick so it stays gone in cabinet mode.
        NSCursor.hide()
        cursors.pollTriggers()
        overlay.cursorStates = cursors.cursors.map { calibrated($0) }
        pollGamepad()
    }

    /// Remaps a gun cursor through its captured on-screen bounds. The gun
    /// camera's field of view is taller than the screen, so raw values only
    /// span part of the virtual range; without this the crosshair stops
    /// short of the top/bottom edges. The system mouse is already
    /// window-normalized and passes through untouched. A gun without a
    /// stored calibration keeps the raw mapping.
    private func calibrated(_ state: CursorState) -> CursorState {
        guard state.id != 0,
              let calibration = calibration(for: state) else {
            return state
        }
        var copy = state
        copy.x = Swift.min(Swift.max((state.x * 4095 - calibration.xMin) / (calibration.xMax - calibration.xMin), 0), 1)
        copy.y = Swift.min(Swift.max((state.y * 4095 - calibration.yMin) / (calibration.yMax - calibration.yMin), 0), 1)
        return copy
    }

    /// Calibration entry for a cursor: by player number when classified,
    /// otherwise by the slot in the device name ("Mamer Gun N Mouse").
    private func calibration(for state: CursorState) -> GunCalibrationConfig? {
        let candidate: GunCalibrationConfig?
        if let player = state.player, let calibration = gunCalibration?[player] {
            candidate = calibration
        } else if let digit = state.name.filter(\.isNumber).first,
                  let slot = Int(String(digit)) {
            candidate = gunCalibration?[slot]
        } else {
            candidate = nil
        }
        guard let candidate, candidate.xMax > candidate.xMin, candidate.yMax > candidate.yMin else {
            return nil
        }
        return candidate
    }

    // MARK: - Input

    private func pollGamepad() {
        for button in gamepad.pollButtonPresses() {
            apply(inputRouter.action(forButton: button, filterModeActive: libraryVC.filterModeActive))
        }

        let dpad = gamepad.dpad
        let now = ProcessInfo.processInfo.systemUptime
        apply(inputRouter.action(
            forDpadX: dpad.x,
            y: dpad.y,
            at: now,
            filterModeActive: libraryVC.filterModeActive
        ))
    }

    private func apply(_ action: CabinetInputRouter.Action) {
        switch action {
        case .activateFilter:
            libraryVC.activateFilter()
        case .launchSelected:
            libraryVC.launchSelected()
        case .enterFilterMode:
            libraryVC.enterFilterMode()
        case .exitFilterMode:
            libraryVC.exitFilterMode()
        case .moveFilterFocus(let dx, let dy):
            libraryVC.moveFilterFocus(dx: dx, dy: dy)
        case .moveSelection(let dx, let dy):
            libraryVC.moveSelection(dx: dx, dy: dy)
        case .scrollGrid(let dx):
            libraryVC.scrollGrid(direction: dx)
        case .toggleFavorite:
            libraryVC.toggleFavoriteSelected()
        case .switchPanel(let dx):
            switchPanel(direction: dx)
        case .exitCabinet:
            exit()
        case .activateFilterChip, .scrollFilter, .launch, .none:
            break
        }
    }

    // MARK: - Panel controls

    /// Coalesces the double activation one press produces (OS click plus
    /// cursor trigger) and routes painted panel controls like their
    /// physical equivalents.
    private var lastPanelControl: (control: CabinetBezelView.PanelControl, time: TimeInterval)?

    private func handlePanelControl(_ control: CabinetBezelView.PanelControl) {        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPanelControl, last.control == control, now - last.time < Self.triggerCoalesceWindow {
            return
        }
        lastPanelControl = (control, now)
        // Panel presses interpret through the same router as gamepad
        // buttons, so select behaves exactly like A or a mouse click on
        // whatever is focused.
        let action = inputRouter.action(forPanelControl: control, filterModeActive: libraryVC.filterModeActive)
        if action == .launchSelected {
            // Delay the launch a beat so the button's press animation reads
            // before the game takes over the screen.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                self?.apply(action)
            }
        } else {
            apply(action)
        }
    }

    // MARK: - Control selector (docked gun)

    /// A press on the docked gun (mouse click or gun trigger — coalesced
    /// like the other panel inputs) toggles the light-gun-only grid filter
    /// A docked controller in the control-selector panel was pressed
    /// (mouse click or gun trigger). Toggles that choice: selecting it
    /// restricts the grid to its games, pressing it again clears the
    /// filter. Choices are mutually exclusive.
    private func handleSelectorPress(_ choice: ControlChoice, at point: NSPoint) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastGunPress, now - last.time < Self.triggerCoalesceWindow,
           abs(point.x - last.point.x) < Self.triggerCoalesceRadius,
           abs(point.y - last.point.y) < Self.triggerCoalesceRadius {
            return
        }
        lastGunPress = (point, now)

        let selected = bezel.selectedChoice == choice ? nil : choice
        bezel.setSelected(selected)
        bezel.flash(choice)
        libraryVC.setControlChoice(selected)
        flashMarquee(selected.map(\.filterMarquee) ?? "All games")
    }

    /// Swaps the mounted bezel panel in `direction` (-1 previous, +1 next).
    /// A docked-controller selection does not carry across panel swaps.
    private func switchPanel(direction: Int = 1) {
        let kinds = CabinetPanelKind.allCases
        guard let index = kinds.firstIndex(of: panelKind) else { return }
        let next = kinds[(index + direction + kinds.count) % kinds.count]
        panelKind = next
        bezel.panelKind = next
        bezel.setSelected(nil)
        libraryVC.setControlChoice(nil)
        flashMarquee("Panel: \(next.title)")
    }

    // MARK: - Launch

    private func launch(_ game: GameDefinition) {
        launchService.launch(game, lightGuns: true, context: .cabinet)
    }

    // MARK: - Sinden border

    /// Flips the manual Sinden border override and flashes the new state on
    /// the marquee so cabinet users get feedback without leaving the grid.
    private func toggleSindenBorder() {
        guard let enabled = manualSindenBorderToggle() else {
            flashMarquee("Sinden border: unavailable")
            return
        }
        flashMarquee(enabled ? "Sinden border: ON" : "Sinden border: OFF")
    }

    /// Shows a transient message on the marquee, then restores the selected
    /// game's title.
    private func flashMarquee(_ text: String) {
        marqueeRestoreTask?.cancel()
        bezel.marqueeText = text
        marqueeRestoreTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.bezel.marqueeText = self?.libraryVC.selectedGame?.title ?? ""
        }
    }

    /// Gives the seized pad back so the emulator's SDL can open it as
    /// player 1 instead of fighting Mamer over exclusive access.
    func suspendGamepadForGame() {
        gamepad.stop()
    }

    /// Restores cabinet navigation once the game exits.
    func restoreAfterGame() {
        window?.makeKeyAndOrderFront(nil)
        gamepad.start()
    }

    // MARK: - Teardown

    /// Removes notification subscriptions before release. Called by the app
    /// delegate on the main actor; no deinit main-actor hop is needed.
    func tearDown() {
        bezelLoadTask?.cancel()
        bezelLoadTask = nil
        marqueeRestoreTask?.cancel()
        marqueeRestoreTask = nil
        removeCursorObservers()
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        pollTimer?.invalidate()
        pollTimer = nil
        gamepad.stop()
        libraryVC?.tearDown()
    }

    // MARK: - Bezel

    private func loadBezelImageIfNeeded(_ mameDirectory: URL) {
        guard bezel.bezelImage == nil, bezelLoadTask == nil else { return }
        bezelLoadTask = Task { [weak self] in
            let image = await Self.loadBezelImage(mameDirectory: mameDirectory)
            guard let self else { return }
            self.bezelLoadTask = nil
            guard !Task.isCancelled else { return }
            if self.bezel.bezelImage == nil {
                self.bezel.bezelImage = image
            }
        }
    }

    /// Nonisolated async work runs off the main actor, so cabinet entry does
    /// not block on the PNG render/file read.
    private nonisolated static func loadBezelImage(mameDirectory: URL) async -> NSImage? {
        FallbackBezelGenerator.loadBezelImage(mameDirectory: mameDirectory)
    }

    private func handleGunTrigger(_ cursor: CursorState) {
        // A running game owns the screen: shots are gameplay, not cabinet
        // navigation. Without this every in-game trigger press resolves a
        // grid hit and churns the launch path (and panel/filter controls).
        if library.activeLaunchers.contains(where: { $0.isRunning }) {
            return
        }
        let cursor = calibrated(cursor)
        let point = NSPoint(x: cursor.x * overlay.bounds.width, y: (1 - cursor.y) * overlay.bounds.height)
        // Mouse-mode guns fire twice per press: macOS synthesizes system
        // mouse events for the same physical trigger while the HID record
        // arms its own trigger, and some guns expose two HID interfaces.
        // Coalesce triggers that land at the same spot within a press's
        // lifetime so a toggle (favourites chip, filter chip) is not
        // switched on and straight back off.
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastTrigger, now - last.time < Self.triggerCoalesceWindow,
           abs(point.x - last.point.x) < Self.triggerCoalesceRadius,
           abs(point.y - last.point.y) < Self.triggerCoalesceRadius {
            return
        }
        lastTrigger = (point: point, time: now)

        overlay.noteTrigger(cursor)

        // Painted control panel deck: only its controls respond here. Shots
        // elsewhere on the deck must never fall through and launch a game.
        let bezelPoint = bezel.convert(point, from: overlay)
        if bezel.isPanelPoint(bezelPoint) {
            if let control = bezel.panelControl(at: bezelPoint) {
                bezel.flashControl(control)
                handlePanelControl(control)
            } else if let choice = bezel.selectorHit(at: bezelPoint) {
                handleSelectorPress(choice, at: point)
            }
            return
        }

        let inView = overlay.convert(point, to: libraryVC.view)
        NSLog("Mamer gun trigger: id=%@ name=%@ x=%.4f y=%.4f -> viewPoint=(%.0f, %.0f) window=%@",
              String(cursor.id), cursor.name, cursor.x, cursor.y, inView.x, inView.y,
              window.map { NSStringFromRect($0.frame) } ?? "none")
        switch inputRouter.action(forGunHit: libraryVC.gunHitTarget(atPointInView: inView)) {
        case .activateFilterChip:
            _ = libraryVC.activateFilterChipAt(pointInView: inView)
        case .scrollFilter(let dx):
            _ = libraryVC.scrollFilterStrip(dx: dx, atPointInView: inView)
        case .launch(let game):
            launch(game)
        default:
            break
        }
    }
}

/// Borderless windows refuse key status by default; the cabinet needs it
/// for keyboard navigation and Escape.
@MainActor
final class CabinetWindow: NSWindow {
    var onEscape: (() -> Void)?
    /// P swaps the bezel panel. Handled here at the window because the
    /// first responder (the grid's collection view) does not reliably
    /// forward unhandled keys up to the view controllers.
    var onSwitchPanel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Fallback for Escape arriving through the responder chain. The
    /// cabinet window controller intercepts Esc with an event monitor
    /// because AppKit routes the first press to full-screen exit before
    /// this chain is ever consulted.
    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onEscape?()
            return
        }
        if event.keyCode == 35 { // P — swap the cabinet panel
            onSwitchPanel?()
            return
        }
        super.keyDown(with: event)
    }
}
