import Foundation

/// One source of gamepad state (d-pad, face buttons) in XInput numbering:
/// A = 1, B = 2, X = 3, Y = 4, LB = 5, RB = 6, Back = 7, Start = 8.
@MainActor
protocol GamepadSource: AnyObject {
    var dpad: (x: Int, y: Int) { get }
    func start()
    func stop()
    /// Buttons pressed since the previous poll.
    func pollButtonPresses() -> Set<Int>
}

/// Facade combining every gamepad source into one view for cabinet
/// navigation. MFi pads (Sony/Microsoft/Nintendo) come through Apple's
/// Game Controller framework; everything else through raw HID.
@MainActor
final class GamepadController {
    private let hid = HIDGamepadSource()
    private let mfi = MFiGamepadSource()

    /// Combined d-pad direction across all sources, clamped to -1...1.
    var dpad: (x: Int, y: Int) {
        let x = Swift.min(Swift.max(hid.dpad.x + mfi.dpad.x, -1), 1)
        let y = Swift.min(Swift.max(hid.dpad.y + mfi.dpad.y, -1), 1)
        return (x, y)
    }

    func start() {
        hid.start()
        mfi.start()
    }

    /// Excludes the seized real guns (daemon mode) from HID navigation
    /// candidates. Virtual gun devices are always excluded.
    func setExcludedGunPIDs(_ excludeReal: Bool) {
        hid.excludeRealGunPIDs = excludeReal
    }

    func stop() {
        hid.stop()
        mfi.stop()
    }

    func pollButtonPresses() -> Set<Int> {
        hid.pollButtonPresses().union(mfi.pollButtonPresses())
    }
}
