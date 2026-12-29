import IOKit.hid

/// Lists the keyboards that are connected now.
public protocol KeyboardListing: Sendable {
    func keyboards() -> [ConnectedKeyboard]
}

/// Lists the mice that are connected now.
public protocol MouseListing: Sendable {
    func mice() -> [ConnectedMouse]
}

public struct InputListerImpl: KeyboardListing, MouseListing {
    /// Tells devices that only pass for keyboards or mice, by maker and model.
    private let isIgnored: @Sendable (_ vendorID: Int, _ productID: Int) -> Bool

    public init(ignoring isIgnored: @escaping @Sendable (_ vendorID: Int, _ productID: Int) -> Bool) {
        self.isIgnored = isIgnored
    }

    public func keyboards() -> [ConnectedKeyboard] { ConnectedKeyboard.all(among: candidates(among: connected())) }
    public func mice() -> [ConnectedMouse] { ConnectedMouse.all(among: candidates(among: connected())) }

    /// Without those that are ignored.
    public func candidates(among devices: Set<IOHIDDevice>) -> [ComputerKeyboard.Candidate] {
        devices.map(ComputerKeyboard.Candidate.init).filter { !isIgnored($0.vendorID, $0.productID) }
    }

    private func connected() -> Set<IOHIDDevice> {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, ComputerKeyboard.Candidate.matching)
        return IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
    }
}
