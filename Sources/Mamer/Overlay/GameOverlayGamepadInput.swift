import Foundation

/// Turns gamepad state into overlay commands while the overlay is open.
@MainActor
protocol GameOverlayGamepadInput: AnyObject {
    var onCommand: ((GameOverlayCommand) -> Void)? { get set }
    func start()
    func stop()
}

/// Polls a `GamepadSource`. Only framework-managed pads by default: the raw
/// HID source seizes devices, which would take them from the running game.
@MainActor
final class PollingGameOverlayGamepadInputImpl: GameOverlayGamepadInput {
    /// XInput numbering, see `GamepadSource`.
    private enum Button {
        static let a = 1
        static let b = 2
    }

    var onCommand: ((GameOverlayCommand) -> Void)?
    private let source: GamepadSource
    private var timer: Timer?
    private var previousY = 0

    init(source: GamepadSource = MFiGamepadSource()) {
        self.source = source
    }

    func start() {
        guard timer == nil else { return }
        source.start()
        // Whatever is held from playing must not act on the menu.
        _ = source.pollButtonPresses()
        previousY = source.dpad.y
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        guard let timer else { return }
        timer.invalidate()
        self.timer = nil
        source.stop()
    }

    func poll() {
        let y = source.dpad.y
        let presses = source.pollButtonPresses()
        if y != previousY {
            previousY = y
            if y > 0 { onCommand?(.up) }
            if y < 0 { onCommand?(.down) }
        }
        if presses.contains(Button.b) {
            onCommand?(.cancel)
        } else if presses.contains(Button.a) {
            onCommand?(.activate)
        }
    }
}
