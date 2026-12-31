import HIDAccess
import GunCalibrationLib
import GunIdentity
import IOKit
import PlayerControl
import XCTest
@testable import OmniEmu

final class GunAimCorrectionSyncTests: XCTestCase {
    private func values(_ report: [UInt8]) -> [UInt16] {
        stride(from: 1, to: 9, by: 2).map { UInt16(report[$0]) | UInt16(report[$0 + 1]) << 8 }
    }

    func testUnfittedOrMissingSendsIdentity() {
        let legacy = GunCalibrationConfig(xMin: 1633, xMax: 3814, yMin: 412, yMax: 3070)
        XCTAssertEqual(values(GunAimCorrectionSyncImpl.report(for: legacy)), [0, 4095, 0, 4095])
        XCTAssertEqual(values(GunAimCorrectionSyncImpl.report(for: nil)), [0, 4095, 0, 4095])
    }

    func testFittedSendsBoundsClampedToUnsigned() {
        let fitted = GunCalibrationConfig(xMin: -20, xMax: 4100.4, yMin: 120, yMax: 3300, fitted: true)
        let report = GunAimCorrectionSyncImpl.report(for: fitted)
        XCTAssertEqual(report[0], 2)
        XCTAssertEqual(values(report), [0, 4100, 120, 3300])
    }

    private final class Sticks: HIDFeatureReportSending {
        var connected: [Int] = []
        var failsToOpen = false
        var status = kIOReturnSuccess
        private(set) var sent: [Int: [UInt8]] = [:]

        func send(to matches: [HIDDeviceMatch], report: (HIDDeviceInfo) -> [UInt8]?) throws(HIDOpenError) -> [HIDReportResult] {
            if failsToOpen { throw HIDOpenError(status: kIOReturnNotPermitted) }
            var results: [HIDReportResult] = []
            for productID in connected {
                let device = HIDDeviceInfo(vendorID: VirtualGunIdentity.vendorID, productID: productID)
                guard matches.contains(.model(vendorID: device.vendorID, productID: productID)), let bytes = report(device) else { continue }
                sent[productID] = bytes
                results.append(HIDReportResult(device: device, status: status))
            }
            return results
        }
    }

    func testEachStickGetsTheCorrectionOfItsOwnGun() throws {
        let sticks = Sticks(), productIDs = GunModel.virtualGunStickPIDs.map(Int.init)
        sticks.connected = productIDs.reversed() + [1]
        var logged: [String] = []
        let fitted = GunCalibrationConfig(xMin: 10, xMax: 4000, yMin: 20, yMax: 3000, fitted: true)
        let second = try XCTUnwrap(productIDs.first { GunModel.virtualSlot(pid: Int32($0)) == 2 })
        GunAimCorrectionSyncImpl(reports: sticks) { logged.append($0) }.sync([2: fitted])
        XCTAssertEqual(Set(sticks.sent.keys), Set(productIDs))
        for (productID, report) in sticks.sent {
            XCTAssertEqual(values(report), productID == second ? [10, 4000, 20, 3000] : [0, 4095, 0, 4095])
        }
        XCTAssertEqual(logged.count, productIDs.count)
    }

    func testTroubleIsLogged() {
        let sticks = Sticks()
        var logged: [String] = []
        let sync = GunAimCorrectionSyncImpl(reports: sticks) { logged.append($0) }
        sync.sync(nil)
        sticks.connected = GunModel.virtualGunStickPIDs.prefix(1).map(Int.init)
        sticks.status = kIOReturnNotResponding
        sync.sync(nil)
        sticks.failsToOpen = true
        sync.sync(nil)
        XCTAssertEqual(logged.count, 3)
        for (line, words) in zip(logged, ["no gun sticks", "send failed (0x", "cannot open"]) { XCTAssertTrue(line.contains(words), line) }
    }
}
