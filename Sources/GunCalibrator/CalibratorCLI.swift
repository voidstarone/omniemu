import AppKit
import Foundation
import IOKit
import OnGunCalibrationLib

/// Standalone command line for the on-gun calibration, e.g.
/// `Mamer.app/Contents/MacOS/gun-calibrator calibrate --commit`.
///
/// Anything that can change a gun's state is a dry run unless `--commit`
/// is given. Family-specific tools live under the family name: the
/// `retroshooter` commands only apply to RetroShooter guns (Retro
/// Shooter pistol, MX24, RS3 Reaper); other gun families calibrate
/// differently.
@MainActor
enum CalibratorCLI {
    static let usage = """
    usage: gun-calibrator [command]

      (no command)                     helper mode, driven by Mamer
      calibrate [--screen N] [--commit]
                                       full-screen on-gun calibration of any supported gun

    RetroShooter guns only (Retro Shooter pistol, MX24, RS3 Reaper):
      retroshooter list                connected guns (IORegistry only, no USB traffic)
      retroshooter probe [--gun PID]   read-only descriptor/serial reads
      retroshooter encode              print each command's request sequence (no USB traffic)
      retroshooter abort [--gun PID] [--commit]
                                       discard an unsaved calibration on the gun
      retroshooter clean [--gun PID] [--commit]
                                       zero the gun's command register

    --gun takes the USB product ID in hex (default 5750 = gun 1).
    Without --commit nothing that can change a gun is transmitted.
    """

    static func run(_ arguments: [String]) throws {
        let options = Options(arguments)
        switch (arguments.first, arguments.dropFirst().first) {
        case ("calibrate", _):
            calibrate(options)
        case ("retroshooter", "list"?):
            retroShooterList()
        case ("retroshooter", "probe"?):
            try retroShooterProbe(productID: options.productID)
        case ("retroshooter", "encode"?):
            retroShooterEncode()
        case ("retroshooter", "abort"?):
            let link = try retroShooterLink(productID: options.productID, commit: options.commit)
            try link.send(.abort)
            try link.clean()
        case ("retroshooter", "clean"?):
            try retroShooterLink(productID: options.productID, commit: options.commit).clean()
        default:
            print(usage)
        }
    }

    // MARK: - calibrate

    private static func calibrate(_ options: Options) {
        if !options.commit {
            print("dry run: shots are logged, nothing is sent to the gun (pass --commit to calibrate)")
        }
        let retroShooter = RetroShooterCalibrationBackend { productID in
            try retroShooterLink(productID: productID, commit: options.commit)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        GunCalibratorMain.buildMenu()
        let overlay = CalibrationOverlayController(registry: OnGunCalibrationRegistry(backends: [retroShooter]))
        overlay.onDismiss = {
            overlay.stop()
            exit(0)
        }
        overlay.present(screenIndex: options.screenIndex)
        withExtendedLifetime(overlay) { app.run() }
    }

    // MARK: - retroshooter

    private static func retroShooterLink(productID: Int, commit: Bool) throws -> RetroShooterLink {
        guard commit else { return RetroShooterDryRunLinkImpl() }
        return try RetroShooterLinkImpl(productID: productID)
    }

    private static func retroShooterList() {
        for productID in RetroShooterCalibrationBackend.productIDs.sorted() {
            guard let service = try? RetroShooterUSBLocator.service(productID: productID) else { continue }
            defer { IOObjectRelease(service) }
            print(String(format: "%04x:%04x  ", RetroShooterCalibrationBackend.vendorID, productID)
                + RetroShooterUSBLocator.describe(service))
        }
    }

    private static func retroShooterProbe(productID: Int) throws {
        let service = try RetroShooterUSBLocator.service(productID: productID)
        // The transport holds its own reference once it exists.
        defer { IOObjectRelease(service) }
        let transport = try RetroShooterUSBTransportImpl(service: service)
        func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined(separator: " ") }
        print("device descriptor:", hex(try transport.getDescriptor(type: 1, index: 0, languageID: 0, length: 18)))
        print("LANGIDs:", hex(try transport.getDescriptor(type: 3, index: 0, languageID: 0, length: 255)))
        let serial = try transport.getDescriptor(type: 3, index: transport.serialStringIndex, languageID: 0x0409, length: 255)
        print("serial string \(transport.serialStringIndex):", hex(serial))
    }

    private static func retroShooterEncode() {
        print("S = read manufacturer string, 1 = read product string; 10 ms after each")
        print("clean -> \(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.clean))")
        for command in RetroShooterCommand.allCases {
            let symbols = RetroShooterSignalEncoder.encode(command.rawValue)
            print(String(format: "0x%02X %@ -> %@", command.rawValue, "\(command)", RetroShooterSignalEncoder.text(symbols)))
        }
    }

    // MARK: - options

    private struct Options {
        var commit = false
        var screenIndex = 0
        var productID = 0x5750

        init(_ arguments: [String]) {
            commit = arguments.contains("--commit")
            if let value = Self.value(after: "--screen", in: arguments), let index = Int(value) {
                screenIndex = index
            }
            if let value = Self.value(after: "--gun", in: arguments), let pid = Int(value, radix: 16) {
                productID = pid
            }
        }

        private static func value(after flag: String, in arguments: [String]) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
    }
}
