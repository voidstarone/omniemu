import Foundation
import PlayerControl

/// The connected gamepads and what is held on them.
@MainActor
public protocol GamepadReading: AnyObject {
    /// In the order they came.
    var connected: [PlayerDevices.Gamepad] { get }
    /// True when a pad came or went since the last time.
    @discardableResult
    func refresh() -> Bool
    /// `sticksAreDpad` lets the left stick stand in for the d-pad, for
    /// consoles without sticks. Nil for a pad that is gone.
    func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput?
}

/// Devices that let players feel the game's steering wheel.
@MainActor
public protocol ForceFeeling: AnyObject {
    /// To be called every frame while there are any. A device without a motor
    /// or of another kind does nothing.
    func feel(_ forces: WheelForces, on id: GamepadID)
    /// Returns once all motors rest.
    func stopForces()
}

/// Whether pads play here or something elsewhere.
@MainActor
public protocol PadGating: AnyObject {
    var isOpen: Bool { get set }
}

/// Pads that may be taken away for something elsewhere. They stay connected,
/// so that everyone keeps theirs.
@MainActor
public final class GatedGamepads: GamepadReading, ForceFeeling, PadGating {
    private let pads: GamepadReading & ForceFeeling

    public init(_ pads: GamepadReading & ForceFeeling) { self.pads = pads }

    public var isOpen = true {
        didSet { if !isOpen { pads.stopForces() } }
    }

    public var connected: [PlayerDevices.Gamepad] { pads.connected }
    public func refresh() -> Bool { pads.refresh() }

    public func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        isOpen ? pads.input(of: id, layout: layout, sticksAreDpad: sticksAreDpad) : nil
    }

    public func feel(_ forces: WheelForces, on id: GamepadID) { if isOpen { pads.feel(forces, on: id) } }
    public func stopForces() { pads.stopForces() }
}

/// Several kinds of device as one, in the order players get them in.
@MainActor
public final class JoinedGamepads: GamepadReading, ForceFeeling {
    private let readers: [GamepadReading & ForceFeeling]

    public init(_ readers: [GamepadReading & ForceFeeling]) { self.readers = readers }

    public var connected: [PlayerDevices.Gamepad] { readers.flatMap(\.connected) }

    public func refresh() -> Bool {
        // Every one of them has to look.
        readers.map { $0.refresh() }.contains(true)
    }

    public func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        readers.lazy.compactMap { $0.input(of: id, layout: layout, sticksAreDpad: sticksAreDpad) }.first
    }

    public func feel(_ forces: WheelForces, on id: GamepadID) { readers.forEach { $0.feel(forces, on: id) } }

    public func stopForces() { readers.forEach { $0.stopForces() } }
}

extension GamepadID {
    /// What pads of this kind are called, for those that do not tell.
    var ownName: String {
        switch kind {
        case Self.gameCubeKind: String(localized: "GameCube Controller")
        case "dualSense": "DualSense"
        case "dualShock4": "DualShock 4"
        default: String(localized: "Gamepad")
        }
    }
}
