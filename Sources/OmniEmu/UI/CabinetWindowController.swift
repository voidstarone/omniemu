import AppKit

/// Full-screen cabinet window. Frames a library grid inside a drawn arcade
/// cabinet bezel, hides the system cursor, and renders one crosshair per
/// physical pointer device. Gun triggers launch whatever game the cursor
/// is over.
@MainActor
final class CabinetWindowController: NSWindowController, NSWindowDelegate, LibrarySearchFocusing, PictureScreen {
    private let library: GameLibrary
    private let fs: FileSystem
    private let favorites: FavoriteStore
    private let artworkLoader: ArtworkImageLoader
    private let launchService: GameLaunchService
    private let cursors: MultiCursorController
    /// Whether the user has cabinet mode turned on. Turned off, it ends if
    /// it is up and cannot be entered.
    var isOffered = false {
        didSet {
            if !isOffered, isActive { exit() }
        }
    }
    /// The screen cabinet mode comes up on, from the next time it does.
    var screenIndex: Int
    /// MAME directory whose generated fallback bezel frames the cabinet UI.
    var mameDirectory: URL? {
        didSet {
            guard mameDirectory != oldValue else { return }
            bezelLoadTask?.cancel()
            bezelLoadTask = nil
            bezel.bezelImage = nil
        }
    }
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
    private var searchView: CabinetSearchView!
    private var pollTimer: Timer?
    /// App-level monitor that intercepts Escape before AppKit's full-screen
    /// handling can consume the first press.
    private var escapeMonitor: Any?
    /// True once exit() started; the full-screen exit transition is async,
    /// so repeated Esc presses must not toggle full-screen again.
    private var isExiting = false
    /// Keeps the window inside its full-screen Space; set up in `init`.
    private var fullScreenGuard: CabinetFullScreenGuard!
    private let gamepad: any CabinetGamepad
    /// Virtual-HID mode: excludes the daemon-seized real guns from
    /// gamepad navigation candidates.
    var gunDaemonEnabled: Bool {
        didSet { gamepad.setRealGunsExcluded(gunDaemonEnabled) }
    }
    private var inputRouter: CabinetInputRouter
    /// The one cursor hide cabinet mode holds; shown again at the top of
    /// the screen, while a menu is open and on exit.
    private let cursorVisibility: any CursorVisibility
    private let app: AppActivating
    private let accessibility: AccessibilityReading
    private let notifications: NotificationCenter
    private let uptime: () -> TimeInterval
    private let menuBarHeight: () -> CGFloat
    private let propModels: SelectorPropModels
    /// A menu from the menu bar is open; the poll timer does not run then.
    private var menuTracking = false
    private var menuTrackingObservers: [NSObjectProtocol] = []
    private var cursorChangeToken: UUID?
    private var cursorTriggerToken: UUID?
    private var bezelLoadTask: Task<Void, Never>?
    private var marqueeRestoreTask: Task<Void, Never>?
    /// Coalesces the duplicate triggers a single gun press produces (see
    /// `handleGunTrigger`).
    private var triggerCoalescer: PressCoalescer<CGPoint>
    /// Coalesces the OS click plus gun trigger a single docked-controller
    /// press produces.
    private var selectorCoalescer: PressCoalescer<CGPoint>
    /// Coalesces the double activation one painted-control press produces
    /// (OS click plus cursor trigger).
    private var panelControlCoalescer: PressCoalescer<CabinetBezelView.PanelControl>
    /// Coins inserted at the cabinet, handed to the next game that takes
    /// them.
    private var coinBank = CoinBank()
    /// Currently mounted bezel panel; P swaps it.
    private var panelKind: CabinetPanelKind = .controls
    /// Docked controllers the control-selector panel offers; Settings can
    /// replace them while the cabinet is open.
    private var controlChoices: [ControlChoice]
    /// Details shown under each grid title; Settings can change them
    /// while the cabinet is open.
    private var tileCaptions: GameTileCaptions
    /// Queued and in-progress marks on the grid's tiles. The cabinet has
    /// no status bar, so the overall progress bar stays on the desktop.
    private let scanProgress: LibraryScanProgress?
    /// Duplicate triggers from one physical press land within this window
    /// and within `triggerCoalesceRadius` points of each other.
    private static let triggerCoalesceWindow: TimeInterval = 0.12
    private static let triggerCoalesceRadius: CGFloat = 24
    /// Told as cabinet mode comes up, before its window is shown.
    var onEnter: (() -> Void)?
    /// Told when the user leaves cabinet mode. Not told for a suspension.
    var onExit: (() -> Void)?
    /// Work to run once a suspension's exit transition finishes.
    private var suspendedWork: (() -> Void)?
    /// Cabinet mode is out of the way for a while (Preferences is open) and
    /// comes back with `resume()`.
    private(set) var isSuspended = false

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
        gunCalibration: [Int: GunCalibrationConfig]? = nil,
        controlChoices: [ControlChoice] = [],
        tileCaptions: GameTileCaptions = GameTileCaptions(),
        scanProgress: LibraryScanProgress? = nil,
        fs: FileSystem,
        app: AppActivating,
        accessibility: AccessibilityReading,
        notifications: NotificationCenter,
        uptime: @escaping () -> TimeInterval,
        menuBarHeight: @escaping () -> CGFloat,
        propModels: SelectorPropModels,
        gamepad: any CabinetGamepad,
        inputRouter: CabinetInputRouter = CabinetInputRouter(),
        cursorVisibility: any CursorVisibility
    ) {
        self.fs = fs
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
        self.controlChoices = controlChoices
        self.tileCaptions = tileCaptions
        self.scanProgress = scanProgress
        self.gamepad = gamepad
        self.inputRouter = inputRouter
        self.cursorVisibility = cursorVisibility
        self.app = app
        self.accessibility = accessibility
        self.notifications = notifications
        self.uptime = uptime
        self.menuBarHeight = menuBarHeight
        self.propModels = propModels
        triggerCoalescer = .nearby(
            window: Self.triggerCoalesceWindow, radius: Self.triggerCoalesceRadius, clock: uptime
        )
        selectorCoalescer = .nearby(
            window: Self.triggerCoalesceWindow, radius: Self.triggerCoalesceRadius, clock: uptime
        )
        panelControlCoalescer = .identical(window: Self.triggerCoalesceWindow, clock: uptime)

        let window = CabinetWindow(contentRect: Self.screen(at: screenIndex).frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .normal
        window.backgroundColor = .black
        // An arcade is dark, whatever the library looks like.
        window.appearance = NSAppearance(named: .darkAqua)
        // A real full-screen Space: hides the dock and menu bar and gives
        // cabinet mode its own Space to swipe into, instead of a borderless
        // window floating over the desktop.
        // Not `.canJoinAllSpaces`: a window that failed to go full screen
        // would then float over every desktop Space.
        window.collectionBehavior = [.fullScreenPrimary, .moveToActiveSpace]
        // mouseMoved events are only delivered to windows that accept them;
        // MultiCursorController's local monitor uses them to track the
        // system cursor in cabinet mode.
        window.acceptsMouseMovedEvents = true
        super.init(window: window)
        window.delegate = self
        fullScreenGuard = CabinetFullScreenGuard(window: window, app: app, notifications: notifications)
        fullScreenGuard.onGiveUp = { [weak self] in
            self?.exit()
        }
        window.onSwitchPanel = { [weak self] in
            self?.switchPanel()
        }
        window.onInsertCoin = { [weak self] in
            self?.apply(.insertCoin)
        }

        buildContent()
        window.onEscape = { [weak self] in self?.exit() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private static func screen(at index: Int) -> NSScreen {
        NSScreen.screens.indices.contains(index) ? NSScreen.screens[index] : (NSScreen.main ?? NSScreen.screens[0])
    }

    private func buildContent() {
        bezel = CabinetBezelView(frame: window?.contentView?.bounds ?? .zero, propModels: propModels)
        bezel.autoresizingMask = [.width, .height]

        libraryVC = CabinetLibraryViewController(
            library: library,
            favorites: favorites,
            artworkLoader: artworkLoader,
            scanProgress: scanProgress,
            accessibility: accessibility,
            notifications: notifications,
            uptime: uptime
        )
        libraryVC.tileCaptions = tileCaptions
        libraryVC.onSelectionChange = { [weak self] game in
            self?.bezel.marqueeText = game?.displayTitle ?? ""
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
        libraryVC.onInsertCoin = { [weak self] in
            self?.apply(.insertCoin)
        }

        overlay = CursorOverlayView(frame: bezel.bounds, uptime: uptime)
        overlay.autoresizingMask = [.width, .height]

        searchView = CabinetSearchView { [library] query, limit in
            GameSearch.results(in: library.filtered(.all), query: query, limit: limit)
        }
        searchView.frame = bezel.bounds
        searchView.autoresizingMask = [.width, .height]
        searchView.onChoose = { [weak self] game in
            self?.launch(game)
        }
        searchView.onDismiss = { [weak self] in
            self?.libraryVC.focusGrid()
        }

        bezel.addSubview(libraryVC.view)
        bezel.addSubview(searchView)
        bezel.addSubview(overlay)

        // Painted panel controls behave like their physical equivalents:
        // the d-pad like a gamepad d-pad, the arrows like grid page scroll.
        bezel.onPanelControl = { [weak self] control, time in
            self?.handlePanelControl(control, pressedAt: time)
        }
        bezel.onSelectorPress = { [weak self] choice, point, time in
            self?.handleSelectorPress(choice, at: point, pressedAt: time)
        }
        bezel.controlChoices = controlChoices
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
        NSLog("OmniEmu cabinet toggle: visible=%@", window?.isVisible == true ? "yes" : "no")
        if window?.isVisible == true {
            exit()
        } else if isOffered {
            enter()
        }
    }

    var isActive: Bool { window?.isVisible == true }

    private func enter() {
        guard let window else { return }
        NSLog("OmniEmu cabinet enter")
        isExiting = false
        isSuspended = false
        suspendedWork = nil
        let screenFrame = Self.screen(at: screenIndex).frame
        if window.frame != screenFrame {
            window.setFrame(screenFrame, display: false)
        }
        // Frame the cabinet UI with the same bezel MAME renders in-game.
        // Rendering the 2560x1440 PNG happens off the main thread.
        if let mameDirectory, bezel.bezelImage == nil {
            loadBezelImageIfNeeded(mameDirectory)
        }
        bezel.marqueeText = libraryVC.selectedGame?.displayTitle ?? ""
        onEnter?()
        // Activate first: AppKit ignores a full-screen request from an
        // inactive app (relaunching straight into cabinet mode).
        app.activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        // Move into a dedicated full-screen Space; covers dock and menu
        // bar. The guard keeps the window invisible until then.
        fullScreenGuard.enter()
        menuTracking = false
        observeMenuTracking()
        updateCursorVisibility()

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
            NSLog("OmniEmu cabinet cursor: id=%@ name=%@ x=%.4f y=%.4f",
                  String(state.id), state.name, state.x, state.y)
        }
        NSLog("OmniEmu cabinet geometry: overlay=(%.0f, %.0f) bezel=(%.0f, %.0f) window=%@",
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
                // A game in the built-in player has a window of its own.
                if event.keyCode == 53, event.window === self?.window { // Escape: close the search first, then the cabinet
                    if let self, self.searchView.isOpen {
                        self.searchView.dismiss()
                    } else {
                        self?.exit()
                    }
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
        beginExit()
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

    /// Marks the exit started and drops the cabinet's UI state and input.
    /// Shared by `exit()` and a full-screen exit AppKit started on its own.
    private func beginExit() {
        isExiting = true
        fullScreenGuard.cancel()
        NSLog("OmniEmu cabinet exit: fullscreen=%@", window?.styleMask.contains(.fullScreen) == true ? "yes" : "no")
        // Leave the filter strip and search behind too: on re-entry A must
        // launch the highlighted game, not activate a still-focused chip.
        searchView.dismiss()
        libraryVC.exitFilterMode()
        releaseInputResources()
    }

    /// The one teardown path shared by `exit()` and `tearDown()`: drops every
    /// input subscription and balances the cursor hide. Idempotent, so
    /// `tearDown()` after `exit()` (or twice) does not double-unhide.
    private func releaseInputResources() {
        cursorVisibility.setHidden(false)
        removeMenuTrackingObservers()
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
    }

    /// Orders the cabinet window out and hands control back once the
    /// full-screen Space is left.
    private func finishExit() {
        window?.orderOut(nil)
        if let work = suspendedWork {
            suspendedWork = nil
            work()
        } else {
            onExit?()
        }
    }

    func reloadArtwork() {
        libraryVC.reloadArtwork()
    }

    // MARK: - Making room for a game

    var isOnScreen: Bool { window?.occlusionState.contains(.visible) == true }

    func dropPictures() {
        libraryVC.dropPictures()
        bezelLoadTask?.cancel()
        bezelLoadTask = nil
        bezel.bezelImage = nil
    }

    func restorePictures() {
        libraryVC.restorePictures()
        // Otherwise the bezel is loaded on entering.
        if isActive, let mameDirectory { loadBezelImageIfNeeded(mameDirectory) }
    }

    // MARK: - Suspension

    /// Leaves cabinet mode without ending it: the other windows stay
    /// hidden and the saved cabinet state is kept. `work` runs once the
    /// full-screen Space is left, so a window it shows lands on the desktop.
    func suspend(then work: @escaping () -> Void) {
        guard isActive, !isExiting else { return }
        isSuspended = true
        suspendedWork = work
        exit()
    }

    /// Stands in for a suspended cabinet it replaces, so `resume()` enters.
    func startSuspended() {
        isSuspended = true
    }

    /// Re-enters cabinet mode after `suspend(then:)`, or ends it for good
    /// where it was turned off meanwhile; a no-op otherwise.
    func resume() {
        guard isSuspended, !isActive else { return }
        guard isOffered else {
            isSuspended = false
            onExit?()
            return
        }
        enter()
    }

    // MARK: - NSWindowDelegate

    /// Leaving full screen any other way (the window's full-screen button,
    /// View > Exit Full Screen, Control-Command-F) leaves cabinet mode too,
    /// back to the windowed library.
    @objc func windowWillExitFullScreen(_ notification: Notification) {
        guard !isExiting else { return }
        beginExit()
    }

    @objc func windowDidExitFullScreen(_ notification: Notification) {
        if isExiting {
            finishExit()
        }
    }

    /// Guard against Escape arriving while the entry transition is still
    /// running: the window would otherwise land in an empty Space.
    @objc func windowWillEnterFullScreen(_ notification: Notification) {
        fullScreenGuard.windowWillEnterFullScreen()
    }

    @objc func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        guard !isExiting else { return }
        fullScreenGuard.windowDidFailToEnterFullScreen()
    }

    @objc func windowDidEnterFullScreen(_ notification: Notification) {
        fullScreenGuard.windowDidEnterFullScreen()
        if isExiting {
            window?.toggleFullScreen(nil)
        }
    }

    private func subscribeToCursors() {
        guard cursorChangeToken == nil, cursorTriggerToken == nil else { return }
        cursorChangeToken = cursors.addChangeObserver { [weak self] in
            self?.overlay?.needsDisplay = true
            self?.updateCursorVisibility()
        }
        cursorTriggerToken = cursors.addTriggerObserver { [weak self] cursor in
            self?.handleGunTrigger(cursor)
        }
    }

    /// Hides the cursor over the cabinet, shows it where the user reaches
    /// for the menu bar or title bar controls, or while a menu is open.
    /// Absolute-mouse guns re-reveal the OS cursor with every report, so a
    /// kept hide is reasserted on each call.
    private func updateCursorVisibility() {
        guard !isExiting, let window, let screen = window.screen ?? NSScreen.main else { return }
        // The pointer is the game's, which may aim with it.
        guard !isGameRunning else { return cursorVisibility.setHidden(false) }
        let hide = CabinetCursorPolicy.shouldHide(
            mouse: NSEvent.mouseLocation,
            screenFrame: screen.frame,
            revealBand: CabinetCursorPolicy.revealBand(menuBarHeight: menuBarHeight()),
            menuTracking: menuTracking
        )
        if hide, cursorVisibility.isHidden {
            cursorVisibility.reassert()
        } else {
            cursorVisibility.setHidden(hide)
        }
    }

    private func observeMenuTracking() {
        guard menuTrackingObservers.isEmpty else { return }
        let center = notifications
        menuTrackingObservers = [
            center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.menuTracking = true
                    self?.updateCursorVisibility()
                }
            },
            center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.menuTracking = false
                    self?.updateCursorVisibility()
                }
            },
        ]
    }

    private func removeMenuTrackingObservers() {
        menuTrackingObservers.forEach(notifications.removeObserver)
        menuTrackingObservers = []
        menuTracking = false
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
        updateCursorVisibility()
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
    /// otherwise by the slot in the device name ("OmniEmu Gun N Mouse").
    private func calibration(for state: CursorState) -> GunCalibrationConfig? {
        // A classified player with no stored entry still falls back to the
        // name's slot, so a mis-set player switch does not drop calibration.
        let byPlayer = state.player.flatMap { gunCalibration?[$0] }
        let byName = GunSlot.slot(player: nil, name: state.name).flatMap { gunCalibration?[$0] }
        guard let candidate = byPlayer ?? byName,
              candidate.xMax > candidate.xMin, candidate.yMax > candidate.yMin else {
            return nil
        }
        return candidate
    }

    // MARK: - Input

    private func pollGamepad() {
        let presses = gamepad.pollButtonPresses()
        // The search owns input while open; drain presses so they do not
        // replay on the grid once it closes.
        guard !searchView.isOpen else { return }
        for button in presses {
            apply(inputRouter.action(forButton: button, filterModeActive: libraryVC.filterModeActive))
        }

        let dpad = gamepad.dpad
        let now = uptime()
        apply(inputRouter.action(
            forDpadX: dpad.x,
            y: dpad.y,
            at: now,
            filterModeActive: libraryVC.filterModeActive
        ))
    }

    /// The single funnel every routed action passes through. Actions that
    /// target a spot on screen (a gun shot on a filter chip or its chevron)
    /// need `pointInView`, the shot's location in the library view; they do
    /// nothing without one.
    private func apply(_ action: CabinetInputRouter.Action, atPointInView pointInView: NSPoint? = nil) {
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
        case .insertCoin:
            insertCoin()
        case .exitCabinet:
            exit()
        case .activateFilterChip:
            if let pointInView {
                _ = libraryVC.activateFilterChipAt(pointInView: pointInView)
            }
        case .scrollFilter(let dx):
            if let pointInView {
                _ = libraryVC.scrollFilterStrip(dx: dx, atPointInView: pointInView)
            }
        case .select(let game):
            libraryVC.select(game)
        case .launch(let game):
            launch(game)
        case .none:
            break
        }
    }

    // MARK: - Panel controls

    /// Routes a painted panel control (mouse click or gun hit) like its
    /// physical equivalent, dropping the duplicate activation one press
    /// produces (OS click plus cursor trigger). `time` is the input's own
    /// timestamp, so an echo delivered late still coalesces. The press
    /// animates here, once, whichever path delivered it.
    private func handlePanelControl(_ control: CabinetBezelView.PanelControl, pressedAt time: TimeInterval?) {
        guard panelControlCoalescer.accept(control, at: time) else { return }
        bezel.flashControl(control)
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

    // MARK: - Control selector (docked controllers)

    /// A docked controller in the control-selector panel was pressed (mouse
    /// click or gun trigger, coalesced like the other panel inputs). Toggles
    /// that choice: selecting it restricts the grid to its games, pressing
    /// it again clears the filter. Choices are mutually exclusive.
    private func handleSelectorPress(_ choice: ControlChoice, at point: NSPoint, pressedAt time: TimeInterval?) {
        guard selectorCoalescer.accept(point, at: time) else { return }

        let selected = bezel.selectedChoice == choice ? nil : choice
        bezel.setSelected(selected)
        bezel.flash(choice)
        libraryVC.setControlChoice(selected)
        flashMarquee(selected.map(\.filterMarquee) ?? String(localized: "All games"))
    }

    /// Replaces the docked controllers the control-selector panel offers
    /// (Settings saved a new selection). When the selected choice is
    /// removed, its grid filter is cleared with it.
    func setTileCaptions(_ captions: GameTileCaptions) {
        tileCaptions = captions
        libraryVC?.tileCaptions = captions
    }

    func setControlChoices(_ choices: [ControlChoice]) {
        controlChoices = choices
        guard bezel != nil else { return }
        let removedSelection = bezel.selectedChoice.map { !choices.contains($0) } ?? false
        bezel.controlChoices = choices
        if removedSelection {
            libraryVC.setControlChoice(nil)
        }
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
        flashMarquee(String(localized: "Panel: \(next.title)"))
    }

    // MARK: - Search

    /// Library > Search (⌘F) while the cabinet is in front: opens the
    /// Spotlight-style search over the grid.
    @objc func focusSearch(_ sender: Any?) {
        guard isActive, !isExiting else { return }
        searchView.present()
    }

    // MARK: - Launch

    /// Inserted coins go with the game when its backend has a coin
    /// mechanism (MAME arcade machines); otherwise they stay in the bank
    /// for the next game that does.
    private func launch(_ game: GameDefinition) {
        let credits = launchService.acceptsCoins(for: game) ? coinBank.credits : 0
        launchService.launch(game, lightGuns: true, context: .cabinet, credits: credits) { [weak self] in
            guard let self, credits > 0 else { return }
            self.coinBank.withdrawAll()
            self.bezel.setCredits(self.coinBank.credits)
        }
    }

    // MARK: - Coins

    /// Drops a coin into the cabinet's coin slot: one more credit for the
    /// next arcade game launched. The token animation plays on the
    /// controls panel; other panels have no slot, so the marquee reports
    /// the count instead.
    private func insertCoin() {
        guard coinBank.insert() else {
            flashMarquee(String(localized: "Coin box full"))
            return
        }
        bezel.insertCoin(showingCredits: coinBank.credits)
        if panelKind != .controls {
            flashMarquee(String(localized: "Credits: \(coinBank.credits)"))
        }
    }

    // MARK: - Sinden border

    /// Flips the manual Sinden border override and flashes the new state on
    /// the marquee so cabinet users get feedback without leaving the grid.
    private func toggleSindenBorder() {
        guard let enabled = manualSindenBorderToggle() else {
            flashMarquee(String(localized: "Sinden border: unavailable"))
            return
        }
        flashMarquee(enabled ? String(localized: "Sinden border: ON") : String(localized: "Sinden border: OFF"))
    }

    /// Shows a transient message on the marquee, then restores the selected
    /// game's title.
    func flashMarquee(_ text: String) {
        marqueeRestoreTask?.cancel()
        bezel.marqueeText = text
        marqueeRestoreTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.bezel.marqueeText = self?.libraryVC.selectedGame?.displayTitle ?? ""
        }
    }

    /// Gives the seized pad back so the emulator's SDL can open it as
    /// player 1 instead of fighting OmniEmu over exclusive access.
    func suspendGamepadForGame() {
        gamepad.stop()
    }

    /// Restores cabinet navigation once the game exits.
    func restoreAfterGame() {
        window?.makeKeyAndOrderFront(nil)
        if isActive, !isExiting {
            fullScreenGuard.ensureFullScreen()
        }
        gamepad.start()
    }

    // MARK: - Teardown

    /// Removes notification subscriptions before release. Called by the app
    /// delegate on the main actor; no deinit main-actor hop is needed.
    func tearDown() {
        bezelLoadTask?.cancel()
        bezelLoadTask = nil
        fullScreenGuard?.cancel()
        marqueeRestoreTask?.cancel()
        marqueeRestoreTask = nil
        releaseInputResources()
        libraryVC?.tearDown()
    }

    // MARK: - Bezel

    private func loadBezelImageIfNeeded(_ mameDirectory: URL) {
        guard bezel.bezelImage == nil, bezelLoadTask == nil else { return }
        bezelLoadTask = Task { [weak self] in
            guard let fs = self?.fs else { return }
            let image = await Self.loadBezelImage(mameDirectory: mameDirectory, fs: fs)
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
    private nonisolated static func loadBezelImage(mameDirectory: URL, fs: FileSystem) async -> NSImage? {
        FallbackBezelGenerator.loadBezelImage(mameDirectory: mameDirectory, fs: fs)
    }

    /// What a gun shot landed on.
    private enum GunTarget {
        /// A painted panel control.
        case panelControl(CabinetBezelView.PanelControl)
        /// A docked controller in the control-selector panel.
        case selector(ControlChoice)
        /// The painted deck, but no control: swallowed so a stray shot
        /// cannot fall through and launch a game.
        case deck
        /// The library view, at `point` in its coordinates.
        case library(point: NSPoint, hit: CabinetInputRouter.GunHit)
    }

    private var isGameRunning: Bool { library.activeLaunchers.contains { $0.isRunning } }

    private func handleGunTrigger(_ cursor: CursorState) {
        // A running game owns the screen: shots are gameplay, not cabinet
        // navigation. Without this every in-game trigger press resolves a
        // grid hit and churns the launch path (and panel/filter controls).
        guard !isGameRunning else { return }
        // Shots must not launch grid games hidden behind the search.
        guard !searchView.isOpen else { return }
        let cursor = calibrated(cursor)
        let point = NSPoint(x: cursor.x * overlay.bounds.width, y: (1 - cursor.y) * overlay.bounds.height)
        // Mouse-mode guns fire twice per press: macOS synthesizes system
        // mouse events for the same physical trigger while the HID record
        // arms its own trigger, and some guns expose two HID interfaces.
        // Coalesce triggers that land at the same spot within a press's
        // lifetime so a toggle (favourites chip, filter chip) is not
        // switched on and straight back off.
        guard triggerCoalescer.accept(point, at: cursor.triggerTime) else { return }

        overlay.noteTrigger(cursor)

        switch resolveHit(atOverlayPoint: point) {
        case .panelControl(let control):
            handlePanelControl(control, pressedAt: cursor.triggerTime)
        case .selector(let choice):
            handleSelectorPress(choice, at: point, pressedAt: cursor.triggerTime)
        case .deck:
            break
        case .library(let inView, let hit):
            NSLog("OmniEmu gun trigger: id=%@ name=%@ x=%.4f y=%.4f -> viewPoint=(%.0f, %.0f) window=%@",
                  String(cursor.id), cursor.name, cursor.x, cursor.y, inView.x, inView.y,
                  window.map { NSStringFromRect($0.frame) } ?? "none")
            apply(inputRouter.action(forGunHit: hit, selectedGame: libraryVC.selectedGame), atPointInView: inView)
        }
    }

    /// Finds what a shot at `point` (overlay coordinates) landed on. The
    /// painted control panel deck owns its whole band: only its controls
    /// respond there.
    private func resolveHit(atOverlayPoint point: NSPoint) -> GunTarget {
        let bezelPoint = bezel.convert(point, from: overlay)
        if bezel.isPanelPoint(bezelPoint) {
            if let control = bezel.panelControl(at: bezelPoint) {
                return .panelControl(control)
            }
            if let choice = bezel.selectorHit(at: bezelPoint) {
                return .selector(choice)
            }
            return .deck
        }
        let inView = overlay.convert(point, to: libraryVC.view)
        return .library(point: inView, hit: libraryVC.gunHitTarget(atPointInView: inView))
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
    /// 5 inserts a coin, the same key MAME uses for coin 1.
    var onInsertCoin: (() -> Void)?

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
        if event.keyCode == 23, !event.isARepeat { // 5 — insert a coin
            onInsertCoin?()
            return
        }
        super.keyDown(with: event)
    }
}
