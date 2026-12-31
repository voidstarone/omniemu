import Foundation
import HIDAccess
import PlayerControl

/// Adds the pads on GameCube adapters for emulators that read those by
/// themselves. macOS does not know them as gamepads, and what an SDL library
/// makes of an adapter is not how the emulator sees it.
struct GameCubePadFinderImpl: PadFinder {
    let pads: PadFinder
    let devices: HIDDeviceListing

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        let pads = pads.pads(seenBy: emulator, executable: executable)
        guard emulator.readsGameCubeAdapters else { return pads }
        // Only an adapter that is read tells what is plugged in, so all of
        // its sockets count.
        let sockets = devices.devices(matching: GameCubeAdapter.matches).count * GameCubeAdapter.sockets
        return pads.filter { $0.vendorID != GameCubeAdapter.vendorID || $0.productID != GameCubeAdapter.productID }
            + [ConnectedPad](repeating: ConnectedPad(family: .gameCube), count: sockets)
    }
}

/// Reads the controllers on GameCube adapters plugged into the Mac.
@MainActor
final class GameCubePressMonitorImpl: PadPressMonitor {
    private struct Adapter {
        let device: HIDDevice
        var sockets = GameCubeSockets()
    }

    var onChange: ((PadState) -> Void)?
    private let access: HIDDeviceAccessing
    /// The adapter takes its time to listen.
    private let queue = DispatchQueue(label: "OmniEmu.gamecube")
    private var adapters: [ObjectIdentifier: Adapter] = [:]
    private var last = PadState()

    /// - Parameter access: to `GameCubeAdapter.matches`.
    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.detach($0) }
    }

    func start() {
        guard !access.isRunning, let error = access.start() else { return }
        NSLog("OmniEmu: cannot read the GameCube adapter: %d", error.status)
    }

    func stop() {
        access.stop()
        adapters.values.forEach { $0.device.close() }
        adapters = [:]
        last = PadState()
    }

    private func attach(_ device: HIDDevice) {
        guard adapters[device.id] == nil else { return }
        do {
            try device.openForReports { [weak self, id = device.id] in
                guard let report = GameCubeAdapterReport($0) else { return }
                self?.adapters[id]?.sockets.take(report)
                self?.tell()
            }
        } catch {
            NSLog("OmniEmu: cannot read the GameCube adapter: %d", error.status)
            return
        }
        adapters[device.id] = Adapter(device: device)
        queue.async { [output = device.output] in
            _ = output.send(GameCubeAdapter.start, report: Int(GameCubeAdapter.start[0]))
        }
    }

    private func detach(_ device: HIDDevice) {
        guard adapters.removeValue(forKey: device.id) != nil else { return }
        device.close()
        tell()
    }

    private func tell() {
        let pads = adapters.values.flatMap(\.sockets.pads).compactMap { $0 }
        let state = PadState(pressed: pads.isEmpty ? [:] : [.gameCube: pads.reduce(into: []) { $0.formUnion($1.controls) }])
        guard state != last else { return }
        last = state
        onChange?(state)
    }
}

private extension GameCubePad {
    /// By place, as `PadFamily.gameCube` has them.
    static let places: [GameCubeButton: PadControl] = [
        .a: .south, .b: .west, .x: .east, .y: .north, .z: .rightShoulder, .l: .leftTrigger, .r: .rightTrigger,
        .start: .start, .up: .dpadUp, .down: .dpadDown, .left: .dpadLeft, .right: .dpadRight,
    ]

    var controls: Set<PadControl> {
        Set(buttons.compactMap { Self.places[$0] })
            .union(PadControl.pushed(left: stick, right: cStick, leftTrigger: leftTrigger, rightTrigger: rightTrigger))
    }
}

extension PadControl {
    /// Well over halfway, so a diagonal push reads as neither.
    private static let stickThreshold: Float = 0.75, triggerThreshold: Float = 0.5

    /// What sticks and triggers do as buttons.
    static func pushed(left: SIMD2<Float>, right: SIMD2<Float>, leftTrigger: Float, rightTrigger: Float) -> Set<PadControl> {
        let ways: [(PadControl, Float)] = [
            (.leftStickUp, left.y), (.leftStickDown, -left.y), (.leftStickLeft, -left.x), (.leftStickRight, left.x),
            (.rightStickUp, right.y), (.rightStickDown, -right.y), (.rightStickLeft, -right.x), (.rightStickRight, right.x),
        ]
        let triggers: [(PadControl, Float)] = [(.leftTrigger, leftTrigger), (.rightTrigger, rightTrigger)]
        return Set(ways.filter { $0.1 > stickThreshold }.map(\.0) + triggers.filter { $0.1 > triggerThreshold }.map(\.0))
    }
}
