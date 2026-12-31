import Foundation
import PlayerControl

/// Everything plugged into the TV that players hold, for one frame.
public struct StreamedInput: Equatable, Sendable {
    public var guns: [StreamedGun]
    public var pads: [StreamedPad]

    public init(guns: [StreamedGun] = [], pads: [StreamedPad] = []) {
        self.guns = guns
        self.pads = pads
    }
}

@MainActor
public protocol StreamedGunSource: AnyObject {
    /// By slot.
    var guns: [StreamedGun] { get }
}

@MainActor
public protocol StreamedPadSource: AnyObject {
    /// By slot.
    var pads: [StreamedPad] { get }
}

/// Looks at the TV's devices once a frame, for both boards of a linked game.
@MainActor
public final class SharedStreamInput: StreamedGunSource, StreamedPadSource {
    private let gunReports: StreamedReports<StreamedGun>
    private let padReports: StreamedReports<StreamedPad>
    private let share: (StreamedInput) -> Void
    private var latest = StreamedInput()

    /// - Parameter share: tells the other board, when something changed.
    public init(
        guns: StreamedReports<StreamedGun>, pads: StreamedReports<StreamedPad>, share: @escaping (StreamedInput) -> Void
    ) {
        gunReports = guns
        padReports = pads
        self.share = share
    }

    public func read() {
        let input = StreamedInput(guns: gunReports.take(), pads: padReports.take())
        if input != latest { share(input) }
        latest = input
    }

    public var guns: [StreamedGun] { latest.guns }
    public var pads: [StreamedPad] { latest.pads }
}

/// The same as the right board hears of them.
@MainActor
public final class ForwardedStreamInput: StreamedGunSource, StreamedPadSource {
    private var latest = StreamedInput()

    public init() {}

    public func take(_ input: StreamedInput) { latest = input }
    public var guns: [StreamedGun] { latest.guns }
    public var pads: [StreamedPad] { latest.pads }
}

/// The light guns plugged into the TV. Their aim is as the guns calibrated
/// it themselves.
@MainActor
public final class StreamGuns: GunReading {
    private let source: StreamedGunSource
    /// What the guns' buttons do, by slot.
    private var layouts: [Int: GunButtonLayout]

    public init(source: StreamedGunSource, layouts: [Int: GunButtonLayout]) {
        self.source = source
        self.layouts = layouts
    }

    public func use(_ layouts: [Int: GunButtonLayout]) { self.layouts = layouts }

    public func states() -> [GunState] {
        source.guns.compactMap { GunState(stickReport: $0.report, layout: layouts[$0.slot] ?? .standard) }
    }
}

/// The gamepads connected to the TV.
@MainActor
public final class StreamGamepads: GamepadReading, ForceFeeling {
    private let source: StreamedPadSource
    private let shaker: PadShaking
    private var pads: [(id: GamepadID, slot: Int)] = []
    /// Made when first needed.
    private var motors: [GamepadID: ExpiringForces] = [:]

    public init(source: StreamedPadSource, shaker: PadShaking) {
        self.source = source
        self.shaker = shaker
    }

    public var connected: [PlayerDevices.Gamepad] {
        pads.map { PlayerDevices.Gamepad(id: $0.id, name: String(localized: "\($0.id.ownName) (TV)")) }
    }

    public func refresh() -> Bool {
        // The TV keeps each in its slot.
        let present = source.pads.map { (id: GamepadID(kind: $0.model, number: $0.slot, place: .tv), slot: $0.slot) }
        guard present.map(\.id) != pads.map(\.id) else { return false }
        pads = present
        // Another pad may get the slot.
        for (id, motor) in motors where !present.contains(where: { $0.id == id }) {
            motor.stop()
            motors[id] = nil
        }
        return true
    }

    public func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        guard let slot = pads.first(where: { $0.id == id })?.slot else { return nil }
        return source.pads.first { $0.slot == slot }?.input.arranged(by: layout, sticksAreDpad: sticksAreDpad)
    }

    public func feel(_ forces: WheelForces, on id: GamepadID) {
        guard let slot = pads.first(where: { $0.id == id })?.slot else { return }
        let motor = motors[id] ?? ExpiringForces(output: StreamedPadMotor(slot: slot, shaker: shaker))
        motors[id] = motor
        motor.feel(forces)
    }

    public func stopForces() { motors.values.forEach { $0.stop() } }
}
