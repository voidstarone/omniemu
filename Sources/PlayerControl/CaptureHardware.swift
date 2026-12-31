import AVFoundation

/// Finds microphones and cameras.
public protocol CaptureDeviceFinding: Sendable {
    func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice]
    /// The Mac's usual one; nil when there is none.
    func usualDevice(_ kind: CaptureKind) -> ConnectedCaptureDevice?
}

/// Knows whether the user lets OmniEmu use them.
public protocol CaptureAuthorizing: Sendable {
    func status(_ kind: CaptureKind) -> AVAuthorizationStatus
    /// Answers on any thread.
    func requestAccess(_ kind: CaptureKind, answer: @escaping @Sendable (Bool) -> Void)
}

/// The Mac's own. These two only pass on what AVFoundation says.
public struct CaptureDeviceFinderImpl: CaptureDeviceFinding {
    public init() {}

    public func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: kind.deviceTypes, mediaType: kind.mediaType, position: .unspecified)
            .devices.map(ConnectedCaptureDevice.init)
    }

    public func usualDevice(_ kind: CaptureKind) -> ConnectedCaptureDevice? {
        AVCaptureDevice.default(for: kind.mediaType).map(ConnectedCaptureDevice.init)
    }
}

public struct CaptureAuthorizerImpl: CaptureAuthorizing {
    public init() {}

    public func status(_ kind: CaptureKind) -> AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: kind.mediaType) }

    public func requestAccess(_ kind: CaptureKind, answer: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: kind.mediaType, completionHandler: answer)
    }
}

extension ConnectedCaptureDevice {
    fileprivate init(_ device: AVCaptureDevice) { self.init(id: device.uniqueID, name: device.localizedName) }
}

extension CaptureKind {
    fileprivate var mediaType: AVMediaType {
        switch self {
        case .microphone: .audio
        case .camera: .video
        }
    }

    fileprivate var deviceTypes: [AVCaptureDevice.DeviceType] {
        switch self {
        case .microphone: [.microphone]
        case .camera: [.builtInWideAngleCamera, .external, .continuityCamera]
        }
    }
}
