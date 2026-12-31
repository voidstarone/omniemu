import HIDAccess
import IOKit.hid
@testable import OmniEmu
import PlayerControl
import XCTest

/// What is made of the devices the system lists.
final class DeviceFinderTests: XCTestCase {
    private struct Devices: HIDDeviceListing {
        let devices: [HIDDeviceInfo]
        let expected: Set<HIDUsage>
        enum HIDUsage: Hashable { case usage(Int), primary(Int), model(Int, Int), other }

        init(_ devices: [HIDDeviceInfo], expecting expected: Set<HIDUsage>) {
            self.devices = devices
            self.expected = expected
        }

        func devices(matching matches: [HIDDeviceMatch]) -> [HIDDeviceInfo] {
            let asked = Set(matches.map { match -> HIDUsage in
                switch match {
                case .model(let vendor, let product): .model(vendor, product)
                case .usage(let usage): .usage(usage)
                case .primaryUsage(let usage): .primary(usage)
                case .usageOnPage, .vendor, .genericDesktop: .other
                }
            })
            XCTAssertEqual(asked, expected)
            return devices
        }
    }

    func testBalanceBoardsAreNoRemotes() {
        func remote(_ name: String?, _ transport: String?) -> HIDDeviceInfo { .init(name: name, transport: transport, vendorID: 0x057E, productID: 0x0306) }
        let finder = WiiRemoteFinderImpl(devices: Devices([
            remote("Nintendo RVL-CNT-01", "Bluetooth Low Energy"), remote("Nintendo RVL-WBC-01", "Bluetooth"),
            remote("DolphinBar", "USB"), remote(nil, nil),
        ], expecting: [.model(0x057E, 0x0306), .model(0x057E, 0x0330)]))
        XCTAssertEqual(finder.attached().map(\.isBluetooth), [true, false, false])
    }

    func testPadsKeepWhatTellsThemApart() throws {
        let finder = SystemPadFinderImpl(devices: Devices([
            .init(name: "DualSense", manufacturer: "Sony", serial: "AA-BB-01", vendorID: 0x054C, productID: 0x0CE6, version: 0x100),
            .init(vendorID: 1, productID: 2),
        ], expecting: [.usage(kHIDUsage_GD_GamePad), .usage(kHIDUsage_GD_Joystick)]))
        let pads = finder.attached()
        XCTAssertEqual(pads.map(\.name), ["DualSense", "Gamepad"])
        XCTAssertEqual(pads.map(\.serial), ["AA-BB-01", nil])
        XCTAssertEqual(pads.first?.reference.family, .dualSense)
        XCTAssertEqual(finder.pads(seenBy: .retroArch, executable: "/x"), pads)
    }

    func testGunsAreNeitherKeyboardsNorMice() {
        let lister = InputListerImpl(devices: Devices([
            .init(name: "Desk", vendorID: 1, productID: 1, primaryUsage: kHIDUsage_GD_Keyboard),
            .init(name: "Gun", vendorID: 9, productID: 9, primaryUsage: kHIDUsage_GD_Keyboard),
            .init(name: "Gun", vendorID: 9, productID: 9, primaryUsage: kHIDUsage_GD_Mouse),
            .init(name: "Made Up", transport: "Virtual", vendorID: 3, productID: 3, primaryUsage: kHIDUsage_GD_Mouse),
            .init(name: "G Pro", vendorID: 2, productID: 2, primaryUsage: kHIDUsage_GD_Mouse),
        ], expecting: [
            .primary(kHIDUsage_GD_Keyboard), .primary(kHIDUsage_GD_Mouse), .primary(kHIDUsage_GD_Joystick), .primary(kHIDUsage_GD_GamePad),
        ])) { vendorID, _ in vendorID == 9 }
        XCTAssertEqual(lister.keyboards().map(\.name), [.external("Desk")])
        XCTAssertEqual(lister.mice().map(\.name), ["G Pro"])
    }

    func testSerialPortsAreNamedByTheirUSBDevice() {
        struct Services: SerialServiceListing {
            func services() -> [SerialService] {
                let interface = SerialService.Ancestor(vendorID: 7, productID: 7, locationID: 7)
                return [
                    .init(path: "/dev/cu.usbmodem2", ancestors: [interface, .init(vendorID: 1, productID: 2, locationID: 30)]),
                    .init(path: "/dev/cu.usbmodem1", ancestors: [.init(vendorID: 1, productID: 3, locationID: 20)]),
                    .init(path: "/dev/cu.Bluetooth-Incoming-Port", ancestors: [interface]),
                    .init(path: "/dev/cu.usbmodem3", ancestors: [interface, .init()]),
                    .init(path: "/dev/cu.usbmodem4", ancestors: []),
                    .init(path: nil, ancestors: [interface]),
                    .init(path: "/dev/cu.usbmodem5", ancestors: [.init(vendorID: 1, productID: 4)]),
                ]
            }
        }
        XCTAssertEqual(SerialPortScannerImpl(services: Services()).scan(), [
            SerialPortInfo(path: "/dev/cu.usbmodem5", vendorID: 1, productID: 4, locationID: 0),
            SerialPortInfo(path: "/dev/cu.usbmodem1", vendorID: 1, productID: 3, locationID: 20),
            SerialPortInfo(path: "/dev/cu.usbmodem2", vendorID: 1, productID: 2, locationID: 30),
        ])
    }
}

final class DittoArchiveExtractorTests: XCTestCase {
    private let zip = URL(fileURLWithPath: "/games/doom.zip"), target = URL(fileURLWithPath: "/support/dos/doom")

    func testAnArchiveAppearsOnlyOnceItIsWhole() throws {
        let fs = FakeFS()
        fs.addDir("/support/dos/doom.partial/left-over")
        let runner = ScriptedProcessRunner { request in
            XCTAssertFalse(fs.fileExists(atPath: "/support/dos/doom.partial"), "what an earlier try left is gone")
            fs.addDir(request.arguments.last ?? "")
            return ProcessResult(terminationStatus: 0)
        }
        try DittoArchiveExtractorImpl(files: fs, runner: runner).extract(zip, to: target)
        XCTAssertEqual(runner.requests.map(\.arguments), [["-x", "-k", "/games/doom.zip", "/support/dos/doom.partial"]])
        XCTAssertTrue(fs.fileExists(atPath: target.path))
        XCTAssertFalse(fs.fileExists(atPath: "/support/dos/doom.partial"))
    }

    func testNothingIsLeftOfOneThatFailsOrHangs() {
        for result in [ProcessResult(terminationStatus: 1), ProcessResult(terminationStatus: 15, timedOut: true)] {
            let fs = FakeFS()
            let runner = ScriptedProcessRunner { request in
                fs.addDir(request.arguments.last ?? "")
                return result
            }
            XCTAssertThrowsError(try DittoArchiveExtractorImpl(files: fs, runner: runner).extract(zip, to: target))
            XCTAssertFalse(fs.fileExists(atPath: target.path))
            XCTAssertFalse(fs.fileExists(atPath: "/support/dos/doom.partial"))
        }
    }
}
