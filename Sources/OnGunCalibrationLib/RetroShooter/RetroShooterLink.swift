import Foundation
import IOKit

/// Sends crosshair-calibration commands to one gun.
public protocol RetroShooterLink: AnyObject {
    /// Zeroes the gun's command register (`hhh_hid_clean`).
    func clean() throws
    func send(_ command: RetroShooterCommand) throws
}

/// The real channel: each symbol is one string-descriptor read
/// (manufacturer = shift, product = set bit 0), 10 ms apart. No checksum,
/// no acknowledgement: the vendor tool cannot detect a lost command either.
public final class RetroShooterLinkImpl: RetroShooterLink {
    private let transport: RetroShooterUSBTransport
    private let sleep: (TimeInterval) -> Void
    /// Deliberately NOT the gun's language (0x0409, what Windows asks
    /// for): macOS answers string requests in a device's own languages
    /// from its descriptor cache (~20 us, the gun never sees them), so
    /// every symbol would be lost. A language the gun does not list is
    /// never cached and always reaches the device (~250 us, measured
    /// 2026-12-10); the firmware ignores the language and only looks at
    /// which string is read.
    static let uncachedLanguageID: UInt16 = 0x0407
    private let languageID = RetroShooterLinkImpl.uncachedLanguageID
    private let length: UInt16 = 255

    public init(transport: RetroShooterUSBTransport, sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.transport = transport
        self.sleep = sleep
    }

    /// Link to the connected gun with the given USB product ID.
    public convenience init(productID: Int) throws {
        let service = try RetroShooterUSBLocator.service(productID: productID)
        // The transport takes its own reference through the plug-in
        // interface; ours is only needed until it exists.
        defer { IOObjectRelease(service) }
        try self.init(transport: RetroShooterUSBTransportImpl(service: service))
    }

    public func clean() throws { try emit(RetroShooterSignalEncoder.clean) }

    public func send(_ command: RetroShooterCommand) throws { try emit(RetroShooterSignalEncoder.encode(command.rawValue)) }

    private func emit(_ symbols: [RetroShooterSignalSymbol]) throws {
        for symbol in symbols {
            let index = symbol == .shift ? transport.manufacturerStringIndex : transport.productStringIndex
            _ = try transport.getDescriptor(type: 3, index: index, languageID: languageID, length: length)
            sleep(RetroShooterTiming.interSymbolDelay)
        }
    }
}

/// Logs what would be sent and transmits nothing.
public final class RetroShooterDryRunLinkImpl: RetroShooterLink {
    private let log: (String) -> Void

    public init(log: @escaping (String) -> Void = { print($0) }) { self.log = log }

    public func clean() {
        log("[dry-run] clean -> \(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.clean))")
    }

    public func send(_ command: RetroShooterCommand) {
        log(String(format: "[dry-run] 0x%02X %@ -> %@", command.rawValue, "\(command)",
                   RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.encode(command.rawValue))))
    }
}
