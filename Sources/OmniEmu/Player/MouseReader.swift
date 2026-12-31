import HIDAccess
import IOKit.hid
import PlayerControl

/// Reads every mouse by itself, though macOS joins them into one pointer.
@MainActor
protocol MouseReading: AnyObject {
    /// Called with the held buttons, counted from 0 by mouse, whenever they
    /// change.
    var onButtons: (([MouseID: Set<Int>]) -> Void)? { get set }
    /// Called with how far a mouse moved right and down.
    var onMove: ((_ mouse: MouseID, _ x: Double, _ y: Double) -> Void)? { get set }
    /// False when macOS does not let OmniEmu read them.
    func start() -> Bool
    /// Must be called before the reader is let go.
    func stop()
}

@MainActor
final class MouseReaderImpl: MouseReading {
    /// Mice report up to thousands of times a second, far more often than a
    /// game looks.
    private static let reportInterval = Duration.milliseconds(4)

    var onButtons: (([MouseID: Set<Int>]) -> Void)?
    var onMove: ((MouseID, Double, Double) -> Void)?

    private let sessions: DeviceSessions
    private var mice = HeldMice<ObjectIdentifier>()
    private var reporting: Task<Void, Never>?

    static let matches = [HIDDeviceMatch.usage(kHIDUsage_GD_Mouse)]

    /// - Parameter access: to `matches`.
    init(access: HIDDeviceAccessing, permission: InputMonitoringPermission) {
        sessions = DeviceSessions(access: access, permission: permission)
        sessions.onAttach = { [weak self] in self?.mice.add($0.id, of: ComputerKeyboard.Candidate($0.info).unit) }
        sessions.onDetach = { [weak self] device in self?.update { $0.remove(device.id) } }
        sessions.onValue = { [weak self] value, device in
            guard let event = MouseEvent(
                usagePage: value.element.usagePage, usage: value.element.usage, value: value.value,
                isRelative: value.element.logicalMin < 0
            ) else { return }
            self?.update { $0.take(event, from: device.id) }
        }
    }

    func start() -> Bool { sessions.start() }

    func stop() {
        sessions.stop()
        reporting?.cancel()
        reporting = nil
        mice = HeldMice()
    }

    private func update(_ work: (inout HeldMice<ObjectIdentifier>) -> Void) {
        let before = mice.buttons
        work(&mice)
        if mice.buttons != before { onButtons?(mice.buttons) }
        guard mice.hasMoved, reporting == nil else { return }
        reporting = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.reportInterval)) != nil else { return }
            self?.reportMoves()
        }
    }

    private func reportMoves() {
        reporting = nil
        for (mouse, move) in mice.takeMoves() { onMove?(mouse, Double(move.x), Double(move.y)) }
    }
}
