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

/// A gamepad source that can see the physical guns and must leave them
/// alone while the gun daemon has seized them.
@MainActor
protocol RealGunExcludingGamepadSource: GamepadSource {
    var excludeRealGunPIDs: Bool { get set }
}

extension HIDGamepadSource: RealGunExcludingGamepadSource {}

/// Facade combining every gamepad source into one view for cabinet
/// navigation. By default MFi pads (Sony/Microsoft/Nintendo) come through
/// Apple's Game Controller framework and everything else through raw HID.
@MainActor
final class GamepadController {
    private let sources: [GamepadSource]

    /// - Parameter sources: Polled in order; defaults to raw HID, then MFi.
    init(sources: [GamepadSource] = [HIDGamepadSource(), MFiGamepadSource()]) {
        self.sources = sources
    }

    /// Combined d-pad direction across all sources, clamped to -1...1.
    var dpad: (x: Int, y: Int) {
        let sum = sources.reduce((x: 0, y: 0)) { total, source in
            (total.x + source.dpad.x, total.y + source.dpad.y)
        }
        return (Swift.min(Swift.max(sum.x, -1), 1), Swift.min(Swift.max(sum.y, -1), 1))
    }

    func start() {
        for source in sources {
            source.start()
        }
    }

    /// Excludes the seized real guns (daemon mode) from HID navigation
    /// candidates. Virtual gun devices are always excluded.
    func setRealGunsExcluded(_ excluded: Bool) {
        for case let source as RealGunExcludingGamepadSource in sources {
            source.excludeRealGunPIDs = excluded
        }
    }

    func stop() {
        for source in sources {
            source.stop()
        }
    }

    func pollButtonPresses() -> Set<Int> {
        sources.reduce(into: Set<Int>()) { pressed, source in
            pressed.formUnion(source.pollButtonPresses())
        }
    }
}
