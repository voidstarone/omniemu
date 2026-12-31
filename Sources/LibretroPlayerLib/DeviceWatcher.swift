import HIDAccess
import PlayerControl

/// Knows the keyboards and mice, and which one a computer's game is typed on.
@MainActor
public protocol DeviceWatching: AnyObject {
    /// Nil without a keyboard.
    var keyboard: ComputerKeyboard? { get }
    /// All that players can be given.
    var connected: [ConnectedKeyboard] { get }
    var mice: [ConnectedMouse] { get }
    /// Called when any of it changed.
    var onChange: (() -> Void)? { get set }
}

/// Goes by what the devices say of themselves. Lives as long as the process.
@MainActor
public final class DeviceWatcherImpl: DeviceWatching {
    public private(set) var keyboard: ComputerKeyboard?
    public private(set) var connected: [ConnectedKeyboard] = []
    public private(set) var mice: [ConnectedMouse] = []
    public var onChange: (() -> Void)?

    private let monitor: HIDDeviceMonitoring
    private let isIgnored: IgnoredInputs

    /// - Parameter monitor: of `ComputerKeyboard.Candidate.matches`.
    public init(monitor: HIDDeviceMonitoring, ignoring isIgnored: @escaping IgnoredInputs) {
        self.monitor = monitor
        self.isIgnored = isIgnored
        monitor.onChange = { [weak self] in self?.look() }
        monitor.start()
        look()
    }

    private func look() {
        let devices = monitor.devices, candidates = devices.inputs(ignoring: isIgnored)
        let found = ComputerKeyboard(among: devices.map(ComputerKeyboard.Candidate.init))
        let all = ConnectedKeyboard.all(among: candidates), allMice = ConnectedMouse.all(among: candidates)
        guard found != keyboard || all != connected || allMice != mice else { return }
        keyboard = found
        connected = all
        mice = allMice
        onChange?()
    }
}
