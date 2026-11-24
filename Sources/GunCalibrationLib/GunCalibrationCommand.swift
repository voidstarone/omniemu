import Foundation

/// Command sent from Mamer to the gun calibration helper process.
public enum GunCalibrationCommand: Equatable, Sendable {
    /// Presents the calibration overlay on the given screen (index into
    /// NSScreen.screens).
    case start(screenIndex: Int)
    case quit

    /// Notification name this command travels under.
    public var notificationName: String {
        switch self {
        case .start: return GunCalibrationNotificationNames.start
        case .quit: return GunCalibrationNotificationNames.quit
        }
    }

    /// Payload attached to the notification, parsed back by the helper.
    public var userInfo: [String: String] {
        switch self {
        case .start(let screenIndex):
            return ["screenIndex": String(screenIndex)]
        case .quit:
            return [:]
        }
    }
}

/// Notification names the gun calibration command channel uses.
public enum GunCalibrationNotificationNames {
    static let start = "mamer.guncalibration.start"
    static let quit = "mamer.guncalibration.quit"
}

/// Posts gun calibration commands over the distributed notification center.
public protocol GunCalibrationCommandPosting: Sendable {
    func post(_ command: GunCalibrationCommand)
}

public final class GunCalibrationNotificationPoster: GunCalibrationCommandPosting {
    public init() {}

    public func post(_ command: GunCalibrationCommand) {
        DistributedNotificationCenter.default().postNotificationName(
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
    public init() {}

    public func start(handler: @escaping @Sendable (GunCalibrationCommand) -> Void) {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.start),
            object: nil,
            queue: .main
        ) { note in
            let screenIndex = Int(note.userInfo?["screenIndex"] as? String ?? "") ?? 0
            handler(.start(screenIndex: screenIndex))
        }
        center.addObserver(
            forName: NSNotification.Name(GunCalibrationNotificationNames.quit),
            object: nil,
            queue: .main
        ) { _ in handler(.quit) }
    }
}
