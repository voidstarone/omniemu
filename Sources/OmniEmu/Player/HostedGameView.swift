import AppKit
import PlayerControl
import QuartzCore

/// Shows what the player draws in its own process, and tells it what the
/// keyboard and the mouse do. Keeps Tab for the control bar and Escape to quit,
/// unless the game has the whole keyboard, and Control with Option.
@MainActor
final class HostedGameView: NSView {
    private static let escapeKey: UInt16 = 53
    private static let tabKey: UInt16 = 48
    /// How long after a finger macOS may still send clicks made up from it.
    private static let echoTime: TimeInterval = 0.5

    var onQuit: (() -> Void)?
    var onToggleControls: (() -> Void)?
    /// Control and Option were pressed together. Games with the whole keyboard
    /// use both, so there it takes a tap of the two alone.
    var onReleasePointer: (() -> Void)?
    /// The game was clicked while it does not get the mouse.
    var onClickWithoutMouse: (() -> Void)?
    /// Whether the game gets what the mouse does.
    var passesMouse = true {
        didSet {
            guard !passesMouse else { return }
            change {
                $0.mouseButtons = []
                $0.mice = $0.mice?.mapValues { _ in [] }
            }
        }
    }
    /// Whether the keyboards are read one by one, as somebody has one to
    /// themselves.
    var tellsKeyboardsApart = false {
        didSet { if tellsKeyboardsApart != oldValue { readDevices(isKey: window?.isKeyWindow == true) } }
    }
    /// The same for mice.
    var tellsMiceApart = false {
        didSet { if tellsMiceApart != oldValue { readDevices(isKey: window?.isKeyWindow == true) } }
    }
    /// The player's process stands still. It is told of a new size only once
    /// it goes on: dragging the window's edge would fill the pipe to it, and
    /// what came after would be lost.
    var isFrozen = false {
        didSet { if !isFrozen { reportViewport() } }
    }
    /// Told whether macOS keeps OmniEmu from telling the devices apart.
    var onInputBlocked: ((Bool) -> Void)?
    private let keyboards: KeyboardReading?
    private let mice: MouseReading?
    private let send: (HostMessage) -> Void
    private let hosting: LayerHosting
    /// Keeps the pointer visible, to aim or touch with.
    private let showsPointer: Bool
    private let keyboard: KeyboardRole
    private var shown: [(layer: CALayer, place: SharedLayer)] = []
    private var held = HeldInput()
    /// Control and Option are down, and nothing else was since.
    private var isTappingRelease = false
    private var viewport: PlayerViewport?
    private let takesTouch: Bool
    /// When a finger was last on the screen, by the events' clock.
    private var lastFinger = -TimeInterval.infinity

    /// - Parameters:
    ///   - takesTouch: the game has a touch screen, which fingers on the Mac's
    ///     own work, and the mouse too.
    ///   - keyboards: nil where they are never told apart.
    ///   - mice: likewise.
    init(
        showsPointer: Bool, takesTouch: Bool = false, keyboard: KeyboardRole = .gamepad, keyboards: KeyboardReading? = nil, mice: MouseReading? = nil,
        hosting: LayerHosting, notifications: NotificationCenter, send: @escaping (HostMessage) -> Void
    ) {
        self.keyboards = keyboards
        self.mice = mice
        self.keyboard = keyboard
        self.showsPointer = showsPointer
        self.takesTouch = takesTouch
        self.hosting = hosting
        self.send = send
        super.init(frame: .zero)
        wantsLayer = true
        if takesTouch {
            let recognizer = FingerRecognizer()
            recognizer.onChange = { [weak self] in self?.feel($0) }
            addGestureRecognizer(recognizer)
        }
        layer?.backgroundColor = .black
        // Key-up events go to whichever window has the keyboard, so held
        // keys would stick.
        notifications.addObserver(self, selector: #selector(lostKeyboard(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        notifications.addObserver(self, selector: #selector(gotKeyboard(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        notifications.addObserver(self, selector: #selector(changedScreen(_:)), name: NSWindow.didChangeScreenNotification, object: nil)
        keyboards?.onChange = { [weak self] keys in self?.change { $0.keyboards = keys } }
        mice?.onButtons = { [weak self] buttons in
            if self?.passesMouse == true { self?.change { $0.mice = buttons } }
        }
        mice?.onMove = { [weak self] mouse, x, y in
            if self?.passesMouse == true { self?.send(.oneMouseMoved(mouse, x: x, y: y)) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    /// Beside a game on the TV the window is often not in front, and a tap
    /// that only brought it there would be lost.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesTouch }

    // MARK: - The picture

    func show(_ place: SharedLayer) {
        guard let layer = hosting.layer(showing: place.contextID) else { return }
        self.layer?.addSublayer(layer)
        shown.append((layer, place))
        layOut()
        // A player that has only now started has not heard yet.
        viewport = nil
        reportViewport()
    }

    private func layOut() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, place) in shown {
            layer.frame = CGRect(x: bounds.width * place.start, y: 0, width: bounds.width * place.width, height: bounds.height)
        }
        CATransaction.commit()
    }

    private func reportViewport() {
        guard !isFrozen, !shown.isEmpty, let window, bounds.width > 0, bounds.height > 0 else { return }
        let display = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let current = PlayerViewport(
            width: bounds.width, height: bounds.height, scale: window.backingScaleFactor, display: display?.uint32Value
        )
        guard current != viewport else { return }
        viewport = current
        send(.view(current))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layOut()
        reportViewport()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        reportViewport()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reportViewport()
        if window != nil, !showsPointer { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    @objc private func changedScreen(_ notification: Notification) {
        if notification.object as? NSWindow === window { reportViewport() }
    }

    // MARK: - Fingers

    func feel(_ change: FingerTracker.Change, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lastFinger = time
        switch change {
        case .touch(let point):
            if point != nil, let window, !window.isKeyWindow { window.makeKey() }
            self.change { $0.finger = point.flatMap(place) }
        case .twoFingerTap:
            self.change { $0.finger = nil }
            onToggleControls?()
        }
    }

    /// Of a point in the view.
    private func place(of point: CGPoint) -> ScreenPoint? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        return ScreenPoint(x: point.x / bounds.width * 2 - 1, y: 1 - point.y / bounds.height * 2)
    }

    private func isEcho(_ event: NSEvent) -> Bool { takesTouch && (held.finger != nil || event.timestamp - lastFinger < Self.echoTime) }

    // MARK: - The mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { move(event) }
    override func mouseDragged(with event: NSEvent) { move(event) }
    override func rightMouseDragged(with event: NSEvent) { move(event) }
    override func otherMouseDragged(with event: NSEvent) { move(event) }

    override func mouseDown(with event: NSEvent) { press(event) }
    override func rightMouseDown(with event: NSEvent) { press(event) }
    override func otherMouseDown(with event: NSEvent) { press(event) }
    override func mouseUp(with event: NSEvent) { release(event) }
    override func rightMouseUp(with event: NSEvent) { release(event) }
    override func otherMouseUp(with event: NSEvent) { release(event) }

    private func move(_ event: NSEvent) {
        guard passesMouse, !isEcho(event) else { return }
        change { aim(event, in: &$0) }
        send(.mouseMoved(x: event.deltaX, y: event.deltaY))
    }

    private func press(_ event: NSEvent) {
        isTappingRelease = false
        guard !isEcho(event) else { return }
        guard passesMouse else { return onClickWithoutMouse?() ?? () }
        change {
            aim(event, in: &$0)
            $0.mouseButtons.insert(event.buttonNumber)
        }
    }

    private func release(_ event: NSEvent) { change { $0.mouseButtons.remove(event.buttonNumber) } }

    private func aim(_ event: NSEvent, in input: inout HeldInput) {
        guard let place = place(of: convert(event.locationInWindow, from: nil)) else { return }
        (input.aimX, input.aimY) = (place.x, place.y)
    }

    // MARK: - The keyboard

    override func keyDown(with event: NSEvent) {
        isTappingRelease = false
        if keyboard.leavesPlayerKeys, event.keyCode == Self.escapeKey {
            if !event.isARepeat { onQuit?() }
        } else if keyboard.leavesPlayerKeys, event.keyCode == Self.tabKey {
            if !event.isARepeat { onToggleControls?() }
        } else if !event.modifierFlags.contains(.command) {
            change { $0.keys.insert(Int(event.keyCode)) }
        }
    }

    override func keyUp(with event: NSEvent) { change { $0.keys.remove(Int(event.keyCode)) } }

    override func flagsChanged(with event: NSEvent) {
        let hasBoth = event.modifierFlags.isSuperset(of: [.control, .option])
        if keyboard.leavesPlayerKeys, hasBoth { onReleasePointer?() }
        change { ModifierKey(keyCode: Int(event.keyCode))?.update(&$0.keys, flags: event.modifierFlags.rawValue) }
        if !keyboard.leavesPlayerKeys { noticeTap(hasBoth: hasBoth) }
    }

    private func noticeTap(hasBoth: Bool) {
        if hasBoth {
            isTappingRelease = held.mouseButtons.isEmpty && held.keys.allSatisfy { ModifierKey(keyCode: $0) != nil }
        } else if isTappingRelease {
            isTappingRelease = false
            onReleasePointer?()
        }
    }

    @objc private func lostKeyboard(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        isTappingRelease = false
        stopReadingDevices()
        change { $0 = HeldInput(aimX: $0.aimX, aimY: $0.aimY) }
    }

    @objc private func gotKeyboard(_ notification: Notification) {
        if notification.object as? NSWindow === window { readDevices(isKey: true) }
    }

    /// Only while the game has the keyboard: what is typed elsewhere is none
    /// of its business.
    private func readDevices(isKey: Bool) {
        let wantsKeyboards = tellsKeyboardsApart && isKey, wantsMice = tellsMiceApart && isKey
        let hasKeyboards = wantsKeyboards && keyboards?.start() == true, hasMice = wantsMice && mice?.start() == true
        if !hasKeyboards { keyboards?.stop() }
        if !hasMice { mice?.stop() }
        change {
            $0.keyboards = hasKeyboards ? $0.keyboards ?? [:] : nil
            $0.mice = hasMice ? $0.mice ?? [:] : nil
        }
        if isKey { onInputBlocked?(wantsKeyboards != hasKeyboards || wantsMice != hasMice) }
    }

    /// The window closes; nothing must be read any more.
    func stopReadingDevices() {
        keyboards?.stop()
        mice?.stop()
    }

    private func change(_ work: (inout HeldInput) -> Void) {
        let before = held
        work(&held)
        if held != before { send(.input(held)) }
    }
}
