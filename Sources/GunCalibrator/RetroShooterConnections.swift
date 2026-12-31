import Foundation
import IOKit
import OnGunCalibrationLib

/// Opens the channels to connected RetroShooter guns, by USB product ID.
struct RetroShooterConnections {
    let makeTransport: (Int) throws -> RetroShooterUSBTransport
    let makeLink: (Int) throws -> RetroShooterLink
    /// Shows what would be sent and transmits nothing.
    let makeDryRunLink: () -> RetroShooterLink

    static func live() -> RetroShooterConnections {
        func transport(_ productID: Int) throws -> RetroShooterUSBTransport {
            let service = try RetroShooterUSBLocator.service(productID: productID)
            // The transport takes its own reference through the plug-in
            // interface; ours is only needed until it exists.
            defer { IOObjectRelease(service) }
            return try RetroShooterUSBTransportImpl(service: service)
        }
        return RetroShooterConnections(
            makeTransport: transport,
            makeLink: { RetroShooterLinkImpl(transport: try transport($0), sleep: { Thread.sleep(forTimeInterval: $0) }) },
            makeDryRunLink: { RetroShooterDryRunLinkImpl(log: { print($0) }) }
        )
    }
}
