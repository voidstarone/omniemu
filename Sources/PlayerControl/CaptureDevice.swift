import AVFoundation

/// What a console can sense of the room with a device of the Mac.
public enum CaptureKind: String, CaseIterable, Codable, Sendable {
    case microphone, camera

    /// On the player's command line: "--camera automatic" or
    /// "--microphone device:BuiltInMicrophoneDevice".
    public var option: String { "--" + rawValue }
}

/// A microphone or camera of the Mac, or one plugged into it.
public struct ConnectedCaptureDevice: Codable, Hashable, Sendable {
    /// Stays the same when it is plugged in again.
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Lists what is connected now.
public protocol CaptureDeviceListing: Sendable {
    func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice]
    /// The user told macOS to keep OmniEmu from using them.
    func isRefused(_ kind: CaptureKind) -> Bool
}

public struct CaptureDeviceListerImpl: CaptureDeviceListing {
    private let finder: CaptureDeviceFinding
    private let authorizer: CaptureAuthorizing

    public init(finder: CaptureDeviceFinding, authorizer: CaptureAuthorizing) {
        self.finder = finder
        self.authorizer = authorizer
    }

    public func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice] {
        finder.devices(kind)
    }

    public func isRefused(_ kind: CaptureKind) -> Bool {
        [.denied, .restricted].contains(authorizer.status(kind))
    }
}

/// Which device a console senses with.
public enum CaptureSource: Equatable, Sendable {
    private static let automaticText = "automatic", devicePrefix = "device:"

    /// The Mac's usual one. For a game on a TV with a camera, that one.
    case automatic
    /// This one; while it is away, the Mac's usual one.
    case device(id: String)

    public var text: String {
        switch self {
        case .automatic: Self.automaticText
        case .device(let id): Self.devicePrefix + id
        }
    }

    public init?(_ text: String) {
        if text == Self.automaticText {
            self = .automatic
        } else if text.hasPrefix(Self.devicePrefix), text.count > Self.devicePrefix.count {
            self = .device(id: String(text.dropFirst(Self.devicePrefix.count)))
        } else {
            return nil
        }
    }

    public func arguments(for kind: CaptureKind) -> [String] { [kind.option, text] }

    /// Nil when the Mac has none.
    public func device(_ kind: CaptureKind, among finder: CaptureDeviceFinding) -> ConnectedCaptureDevice? {
        if case .device(let id) = self, let chosen = finder.devices(kind).first(where: { $0.id == id }) { return chosen }
        return finder.usualDevice(kind)
    }
}
