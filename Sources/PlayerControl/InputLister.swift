import HIDAccess

/// Lists the keyboards that are connected now.
public protocol KeyboardListing: Sendable {
    func keyboards() -> [ConnectedKeyboard]
}

/// Lists the mice that are connected now.
public protocol MouseListing: Sendable {
    func mice() -> [ConnectedMouse]
}

/// Tells devices that only pass for keyboards or mice, by maker and model.
public typealias IgnoredInputs = @Sendable (_ vendorID: Int, _ productID: Int) -> Bool

public struct InputListerImpl: KeyboardListing, MouseListing {
    private let devices: HIDDeviceListing
    private let isIgnored: IgnoredInputs

    public init(devices: HIDDeviceListing, ignoring isIgnored: @escaping IgnoredInputs) {
        self.devices = devices
        self.isIgnored = isIgnored
    }

    public func keyboards() -> [ConnectedKeyboard] { ConnectedKeyboard.all(among: candidates) }
    public func mice() -> [ConnectedMouse] { ConnectedMouse.all(among: candidates) }

    private var candidates: [ComputerKeyboard.Candidate] {
        devices.devices(matching: ComputerKeyboard.Candidate.matches).inputs(ignoring: isIgnored)
    }
}

extension [HIDDeviceInfo] {
    public func inputs(ignoring isIgnored: IgnoredInputs) -> [ComputerKeyboard.Candidate] {
        map(ComputerKeyboard.Candidate.init).filter { !isIgnored($0.vendorID, $0.productID) }
    }
}
