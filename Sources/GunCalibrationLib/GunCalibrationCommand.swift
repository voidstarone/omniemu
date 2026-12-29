import Foundation

/// Command sent from OmniEmu to the gun calibration helper process.
public enum GunCalibrationCommand: Equatable, Sendable {
    /// Presents the calibration overlay on the given screen (index into
    /// NSScreen.screens).
    case start(screenIndex: Int)
    /// Closes the overlay (Esc pressed in OmniEmu: the helper is often not
    /// the active app, so it never receives the key itself).
    case dismiss
    case quit

    /// Notification name this command travels under.
    public var notificationName: String {
        switch self {
        case .start: return GunCalibrationNotificationNames.start
        case .dismiss: return GunCalibrationNotificationNames.dismiss
        case .quit: return GunCalibrationNotificationNames.quit
        }
    }

    /// Payload attached to the notification, parsed back by the helper.
    public var userInfo: [String: String] {
        switch self {
        case .start(let screenIndex):
            return ["screenIndex": String(screenIndex)]
        case .dismiss, .quit:
            return [:]
        }
    }
}

/// Notification names the gun calibration command channel uses.
public enum GunCalibrationNotificationNames {
    static let start = "omniemu.guncalibration.start"
    static let dismiss = "omniemu.guncalibration.dismiss"
    static let quit = "omniemu.guncalibration.quit"
    /// Helper to OmniEmu: the calibration screen closed; userInfo "saved" is
    /// "1" when at least one gun stored a new calibration.
    public static let closed = "omniemu.guncalibration.closed"
}

/// Helper side: tells OmniEmu the calibration screen closed.
public struct GunCalibrationClosedNotifier {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func post(saved: Bool) {
        center.postNotificationName(
            NSNotification.Name(GunCalibrationNotificationNames.closed), object: nil,
            userInfo: ["saved": saved ? "1" : "0"], deliverImmediately: true)
    }
}

/// Told when the helper's calibration screen closes, and whether a gun
/// stored a new calibration.
public protocol GunCalibrationClosedObserving {
    func start(handler: @escaping @Sendable (_ saved: Bool) -> Void)
}

public final class GunCalibrationClosedObserverImpl: GunCalibrationClosedObserving {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func start(handler: @escaping @Sendable (_ saved: Bool) -> Void) {
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.closed), object: nil, queue: .main
        ) { note in handler(note.userInfo?["saved"] as? String == "1") }
    }
}

/// Posts gun calibration commands over the distributed notification center.
public protocol GunCalibrationCommandPosting: Sendable {
    func post(_ command: GunCalibrationCommand)
}

public final class GunCalibrationNotificationPoster: GunCalibrationCommandPosting, @unchecked Sendable {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func post(_ command: GunCalibrationCommand) {
        center.postNotificationName(
            NSNotification.Name(command.notificationName),
            object: nil,
            userInfo: command.userInfo,
            deliverImmediately: true
        )
    }
}

/// Receives gun calibration commands from the distributed notification center.
public protocol GunCalibrationCommandObserving {
    func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void)
}

public final class GunCalibrationNotificationObserver: GunCalibrationCommandObserving {
    private let center: DistributedNotificationCenter

    public init(center: DistributedNotificationCenter) {
        self.center = center
    }

    public func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void) {
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.start),
            object: nil,
            queue: .main
        ) { note in
            let screenIndex = Int(note.userInfo?["screenIndex"] as? String ?? "") ?? 0
            handler(.start(screenIndex: screenIndex))
        }
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.dismiss),
            object: nil,
            queue: .main
        ) { _ in handler(.dismiss) }
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.quit),
            object: nil,
            queue: .main
        ) { _ in handler(.quit) }
    }
}
