import Foundation
import HIDAccess
import os
import PlayerControl

private extension PlayerInput {
    /// Named as the Dolphin core reads them: Z is R, and the triggers click
    /// as L2 and R2.
    private static let names: [GameCubeButton: JoypadButton] = [
        .a: .a, .b: .b, .x: .x, .y: .y, .left: .left, .right: .right, .down: .down, .up: .up,
        .start: .start, .z: .r, .r: .r2, .l: .l2,
    ]

    init(_ pad: GameCubePad) {
        self.init(buttons: JoypadState(Set(pad.buttons.compactMap { Self.names[$0] })))
        analog.left = pad.stick
        analog.right = pad.cStick
        analog.leftTrigger = pad.leftTrigger
        analog.rightTrigger = pad.rightTrigger
    }
}

/// The motors of one adapter's four controllers, which it is told of at once.
private final class GameCubeMotors: Sendable {
    private struct Socket: ForceOutput {
        let motors: GameCubeMotors
        let number: Int

        func apply(_ forces: WheelForces) {
            motors.turn(number, GameCubeAdapter.turnsMotor(forces.shaking))
        }
    }

    private let turning = OSAllocatedUnfairLock(initialState: [Bool](repeating: false, count: GameCubeAdapter.sockets))
    private let send: @Sendable ([UInt8]) -> Void

    init(send: @escaping @Sendable ([UInt8]) -> Void) { self.send = send }

    func output(of socket: Int) -> ForceOutput { Socket(motors: self, number: socket) }

    private func turn(_ socket: Int, _ turns: Bool) {
        let changed = turning.withLock { turning -> [Bool]? in
            guard turning[socket] != turns else { return nil }
            turning[socket] = turns
            return turning
        }
        if let changed { send(GameCubeAdapter.shake(changed)) }
    }
}

/// GameCube controllers on an adapter plugged into the Mac, which macOS does
/// not know as gamepads. Lives as long as the process.
@MainActor
public final class GameCubeAdapterInput: GamepadReading, ForceFeeling {
    private final class Adapter {
        let device: HIDDevice
        /// Counted from 0.
        let place: Int
        let motors: [ExpiringForces]
        var sockets = GameCubeSockets()

        init(device: HIDDevice, place: Int, motors: GameCubeMotors) {
            self.device = device
            self.place = place
            self.motors = (0 ..< GameCubeAdapter.sockets).map { ExpiringForces(output: motors.output(of: $0)) }
        }
    }

    private let access: HIDDeviceAccessing
    private let log: @Sendable (String) -> Void
    /// The adapter takes its time to listen.
    private let queue = DispatchQueue(label: "OmniEmuPlayer.gamecube")
    private var adapters: [Adapter] = []
    private var known: [GamepadID] = []

    /// - Parameter access: to `GameCubeAdapter.matches`.
    public init(access: HIDDeviceAccessing, log: @escaping @Sendable (String) -> Void) {
        self.access = access
        self.log = log
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.detach($0) }
        if let error = access.start() { report(error.status) }
    }

    public var connected: [PlayerDevices.Gamepad] { known.map { PlayerDevices.Gamepad(id: $0, name: $0.ownName) } }

    public func refresh() -> Bool {
        let present = adapters.sorted { $0.place < $1.place }.flatMap { adapter in
            adapter.sockets.pads.indices.filter { adapter.sockets.pads[$0] != nil }.map { Self.id(adapter, $0) }
        }
        guard present != known else { return false }
        known = present
        return true
    }

    public func input(of id: GamepadID, layout: PlayerInputLayout?, sticksAreDpad: Bool) -> PlayerInput? {
        guard let (adapter, socket) = place(of: id) else { return nil }
        return adapter.sockets.pads[socket].map { PlayerInput($0).arranged(by: layout, sticksAreDpad: sticksAreDpad) }
    }

    public func feel(_ forces: WheelForces, on id: GamepadID) {
        guard let (adapter, socket) = place(of: id) else { return }
        adapter.motors[socket].feel(forces)
    }

    public func stopForces() { adapters.flatMap(\.motors).forEach { $0.stop() } }

    private func place(of id: GamepadID) -> (Adapter, Int)? {
        for adapter in adapters {
            for socket in 0 ..< GameCubeAdapter.sockets where Self.id(adapter, socket) == id { return (adapter, socket) }
        }
        return nil
    }

    /// As the sockets are numbered.
    private static func id(_ adapter: Adapter, _ socket: Int) -> GamepadID {
        GamepadID(kind: GamepadID.gameCubeKind, number: adapter.place * GameCubeAdapter.sockets + socket + 1)
    }

    private func attach(_ device: HIDDevice) {
        guard !adapters.contains(where: { $0.device === device }) else { return }
        let place = (0...).first { place in !adapters.contains { $0.place == place } } ?? 0
        // One after the other, and never on the game's time.
        let send: @Sendable ([UInt8]) -> Void = { [output = device.output, queue, log] bytes in
            queue.async {
                let result = output.send(bytes, report: Int(bytes[0]))
                if result != 0 { log(Self.trouble(result)) }
            }
        }
        let adapter = Adapter(device: device, place: place, motors: GameCubeMotors(send: send))
        do {
            try device.openForReports { [weak adapter] in
                if let report = GameCubeAdapterReport($0) { adapter?.sockets.take(report) }
            }
        } catch {
            report(error.status)
            return
        }
        adapters.append(adapter)
        send(GameCubeAdapter.start)
    }

    private func detach(_ device: HIDDevice) {
        guard adapters.contains(where: { $0.device === device }) else { return }
        adapters.removeAll { $0.device === device }
        device.close()
    }

    private func report(_ status: Int32) { log(Self.trouble(status)) }

    private nonisolated static func trouble(_ status: Int32) -> String {
        "OmniEmuPlayer: cannot reach the GameCube adapter: 0x\(String(UInt32(bitPattern: status), radix: 16))"
    }
}
