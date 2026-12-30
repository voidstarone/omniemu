import Foundation
import GameController

/// Gamepad source backed by Apple's Game Controller framework. Sony,
/// Microsoft and Nintendo pads are claimed by the framework and only
/// deliver usable input through it; raw HID sees a motion-data stream.
///
/// Buttons map to the shared XInput-style numbering used across the app:
/// A = 1, B = 2, X = 3, Y = 4, LB = 5, RB = 6, Back = 7, Start = 8.
/// On DualSense this means Cross/Circle/Square/Triangle/L1/R1/Share/Options.
@MainActor
final class MFiGamepadSource: GamepadSource {
    /// GCController is documented thread-safe but not Sendable-annotated;
    /// this box carries it across the notification closure boundary.
    private struct UncheckedSendable<Wrapped>: @unchecked Sendable {
        let value: Wrapped
    }

    private static let stickThreshold: Float = 0.6

    private var controllers: [GCController] = []
    private var previousButtons: [ObjectIdentifier: Set<Int>] = [:]
    private var observers: [NSObjectProtocol] = []
    private let notifications: NotificationCenter

    private let sticksAreDpad: Bool

    /// - Parameter sticksAreDpad: the left stick steers too.
    init(notifications: NotificationCenter, sticksAreDpad: Bool = false) {
        self.notifications = notifications
        self.sticksAreDpad = sticksAreDpad
    }

    var dpad: (x: Int, y: Int) {
        var x = 0
        var y = 0
        for controller in controllers {
            guard let gamepad = controller.extendedGamepad else { continue }
            let pad = gamepad.dpad
            if pad.left.isPressed { x -= 1 }
            if pad.right.isPressed { x += 1 }
            if pad.up.isPressed { y += 1 }
            if pad.down.isPressed { y -= 1 }
            guard sticksAreDpad else { continue }
            let stick = gamepad.leftThumbstick
            if abs(stick.xAxis.value) > Self.stickThreshold { x += stick.xAxis.value > 0 ? 1 : -1 }
            if abs(stick.yAxis.value) > Self.stickThreshold { y += stick.yAxis.value > 0 ? 1 : -1 }
        }
        x = Swift.min(Swift.max(x, -1), 1)
        y = Swift.min(Swift.max(y, -1), 1)
        return (x, y)
    }

    // MARK: - Lifecycle

    func start() {
        guard observers.isEmpty else { return }
        let center = notifications
        let connect = center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            let box = UncheckedSendable(value: note.object as? GCController)
            Task { @MainActor in self?.attach(box.value) }
        }
        let disconnect = center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            let box = UncheckedSendable(value: note.object as? GCController)
            Task { @MainActor in self?.detach(box.value) }
        }
        observers = [connect, disconnect]
        // Observers first: registering wakes the framework, which then
        // re-delivers connect notifications for already-attached pads.
        for controller in GCController.controllers() {
            attach(controller)
        }
    }

    func stop() {
        for controller in controllers {
            detach(controller)
        }
        for observer in observers {
            notifications.removeObserver(observer)
        }
        observers.removeAll()
    }

    // MARK: - Attach/detach

    private func attach(_ controller: GCController?) {
        guard let controller, controller.extendedGamepad != nil,
              !controllers.contains(where: { $0 === controller }) else { return }
        controllers.append(controller)
        NSLog("OmniEmu mfi gamepad attached: %@ (%@)", controller.vendorName ?? "?", controller.productCategory)
    }

    private func detach(_ controller: GCController?) {
        guard let controller else { return }
        controllers.removeAll { $0 === controller }
        previousButtons[ObjectIdentifier(controller)] = nil
        NSLog("OmniEmu mfi gamepad removed: %@", controller.vendorName ?? "?")
    }

    // MARK: - Polling

    private func buttonSet(_ gamepad: GCExtendedGamepad) -> Set<Int> {
        var set = Set<Int>()
        if gamepad.buttonA.isPressed { set.insert(1) }
        if gamepad.buttonB.isPressed { set.insert(2) }
        if gamepad.buttonX.isPressed { set.insert(3) }
        if gamepad.buttonY.isPressed { set.insert(4) }
        if gamepad.leftShoulder.isPressed { set.insert(5) }
        if gamepad.rightShoulder.isPressed { set.insert(6) }
        if gamepad.buttonOptions?.isPressed == true { set.insert(7) }
        if gamepad.buttonMenu.isPressed { set.insert(8) }
        return set
    }

    func pollButtonPresses() -> Set<Int> {
        var presses = Set<Int>()
        for controller in controllers {
            guard let gamepad = controller.extendedGamepad else { continue }
            let current = buttonSet(gamepad)
            let previous = previousButtons[ObjectIdentifier(controller)] ?? []
            previousButtons[ObjectIdentifier(controller)] = current
            presses.formUnion(current.subtracting(previous))
        }
        return presses
    }
}
