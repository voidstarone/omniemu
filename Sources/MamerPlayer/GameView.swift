import AppKit
import IOSurface
import LibretroPlayerLib
import QuartzCore

/// Shows the game and reads the keyboard: arrows, X and Z for A and B, S
/// and A for X and Y, Q and W for the shoulders, Return for Start, right
/// Shift for Select, Tab for the control bar, Escape to quit.
@MainActor
final class GameView: NSView {
    private static let escapeKey: UInt16 = 53
    private static let tabKey: UInt16 = 48
    private static let rightShiftKey: UInt16 = 60
    /// By key position, so the layout does not depend on the language.
    private static let buttons: [UInt16: JoypadButton] = [
        126: .up, 125: .down, 123: .left, 124: .right,
        7: .a, 6: .b, 1: .x, 0: .y, 12: .l, 13: .r, 36: .start,
    ]

    var onQuit: (() -> Void)?
    var onToggleControls: (() -> Void)?
    var filter: PictureFilter {
        get { renderer.filter }
        set { renderer.filter = newValue }
    }
    private(set) var keyboard = JoypadState()
    /// The mouse as a light gun: left button fires, right one reloads.
    private(set) var mouseGun = GunState()
    /// Keeps the pointer visible, to aim with.
    var showsPointer = false
    private var message: CATextLayer?
    private let renderer: MetalRenderer

    init(renderer: MetalRenderer, notifications: NotificationCenter) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        notifications.addObserver(
            self,
            selector: #selector(releaseKeys),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ frame: VideoFrame, aspectRatio: Double) {
        renderer.draw(frame, aspectRatio: aspectRatio)
    }

    func show(_ surface: IOSurfaceRef, aspectRatio: Double) {
        renderer.draw(surface, aspectRatio: aspectRatio)
    }

    override func makeBackingLayer() -> CALayer { renderer.layer }
    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateDrawableSize()
        if !showsPointer { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    /// Shows a short note over the game for two seconds.
    func flash(_ text: String) {
        message?.removeFromSuperlayer()
        let note = CATextLayer()
        note.string = text
        note.fontSize = 22
        note.alignmentMode = .center
        note.cornerRadius = 8
        note.foregroundColor = NSColor.white.cgColor
        note.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        note.contentsScale = window?.backingScaleFactor ?? 1
        note.frame = CGRect(x: bounds.midX - 260, y: 40, width: 520, height: 32)
        renderer.layer.addSublayer(note)
        message = note
        Task { [weak note] in
            try? await Task.sleep(for: .seconds(2))
            note?.removeFromSuperlayer()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeInKeyWindow], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { aim(event) }
    override func mouseDragged(with event: NSEvent) { aim(event) }
    override func rightMouseDragged(with event: NSEvent) { aim(event) }

    override func mouseDown(with event: NSEvent) {
        aim(event)
        mouseGun.trigger = true
    }

    override func mouseUp(with event: NSEvent) { mouseGun.trigger = false }
    override func rightMouseDown(with event: NSEvent) { mouseGun.offscreenShot = true }
    override func rightMouseUp(with event: NSEvent) { mouseGun.offscreenShot = false }

    private func aim(_ event: NSEvent) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let point = convert(event.locationInWindow, from: nil)
        mouseGun.x = point.x / bounds.width * 2 - 1
        mouseGun.y = 1 - point.y / bounds.height * 2
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Self.escapeKey {
            onQuit?()
        } else if event.keyCode == Self.tabKey {
            if !event.isARepeat { onToggleControls?() }
        } else if let button = Self.buttons[event.keyCode] {
            keyboard[button] = true
        }
    }

    override func keyUp(with event: NSEvent) {
        guard let button = Self.buttons[event.keyCode] else { return }
        keyboard[button] = false
    }

    override func flagsChanged(with event: NSEvent) {
        guard event.keyCode == Self.rightShiftKey else { return }
        keyboard[.select] = event.modifierFlags.contains(.shift)
    }

    /// Key-up events go to whichever app is active, so held keys would stick.
    @objc private func releaseKeys() {
        keyboard = JoypadState()
        mouseGun = GunState(x: mouseGun.x, y: mouseGun.y)
    }

    private func updateDrawableSize() {
        renderer.resize(to: convertToBacking(bounds).size, scale: window?.backingScaleFactor ?? 1)
    }
}
