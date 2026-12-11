import Foundation

/// The slice of the gamepad facade the cabinet window drives. Lets the
/// window controller take its input source by injection (tests pass a
/// scripted pad) instead of constructing the HID/MFi facade itself.
@MainActor
protocol CabinetGamepad: AnyObject {
    /// Combined d-pad direction, each axis clamped to -1...1.
    var dpad: (x: Int, y: Int) { get }
    func start()
    func stop()
    /// Excludes the seized real guns from navigation candidates.
    func setRealGunsExcluded(_ excluded: Bool)
    /// XInput-numbered buttons newly pressed since the last poll.
    func pollButtonPresses() -> Set<Int>
}

extension GamepadController: CabinetGamepad {}
