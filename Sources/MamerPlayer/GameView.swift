import AppKit
import LibretroPlayerLib

/// Shows the game and reads the keyboard: arrows, X and Z for A and B, S
/// and A for X and Y, Q and W for the shoulders, Return for Start, right
/// Shift for Select, Escape to quit.
@MainActor
final class GameView: NSView {
    private static let escapeKey: UInt16 = 53
    private static let rightShiftKey: UInt16 = 60
    /// By key position, so the layout does not depend on the language.
    private static let buttons: [UInt16: JoypadButton] = [
        126: .up, 125: .down, 123: .left, 124: .right,
        7: .a, 6: .b, 1: .x, 0: .y, 12: .l, 13: .r, 36: .start,
    ]

    var onQuit: (() -> Void)?
    private(set) var keyboard = JoypadState()
    private let renderer: MetalRenderer

    init(renderer: MetalRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        NotificationCenter.default.addObserver(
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
        NSCursor.setHiddenUntilMouseMoves(true)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == Self.escapeKey {
            onQuit?()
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
    }

    private func updateDrawableSize() {
        renderer.resize(to: convertToBacking(bounds).size, scale: window?.backingScaleFactor ?? 1)
    }
}
