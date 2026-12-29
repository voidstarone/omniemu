import XCTest
import GunIdentity
@testable import OmniEmu

/// Regression guard for the one contract the compiler cannot check: the
/// OmniEmuGunHID driver extension (C++, DriverKit) keeps its own copy of the
/// gun identity in `OmniEmuGunHIDShared.h` and `Info.plist`, while every
/// Swift target reads the `GunIdentity` module. These tests parse the
/// DEXT's two files from the repo and fail when the sides diverge.
///
/// Values that exist on one side only (nothing to compare):
/// - DEXT only: `kOmniEmuGunPhysicalAxisMax` (1023), the LocationID bases,
///   `kOmniEmuGunStickDeflectionMax`, the input report id and sizes.
/// - Swift only: the manual's 0x5740/0x5741 and the player 3/4 product
///   ids of `PhysicalGunIdentity.onGunCalibrationProductIDs`; the DEXT
///   claims none of them (pinned by `testSwiftKnowsMoreGunsThanTheDextClaims`).
final class GunIdentityDriftTests: XCTestCase {
    // MARK: - DEXT sources

    /// Tests/OmniEmuTests/<this file> -> repo root.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let dextDirectory = repoRoot.appendingPathComponent("Sources/OmniEmuGunHID")

    /// Integer constants of `OmniEmuGunHIDShared.h` by name. Accepts
    /// `... kOmniEmuGunName = <value>;` (constexpr/const/enum style) and
    /// `#define kOmniEmuGunName <value>`, values in hex or decimal with an
    /// optional integer suffix.
    private func loadHeaderConstants() throws -> [String: Int] {
        let url = Self.dextDirectory.appendingPathComponent("OmniEmuGunHIDShared.h")
        let source = try String(contentsOf: url, encoding: .utf8)
        let number = "(0[xX][0-9A-Fa-f]+|[0-9]+)[uUlL]*"
        let patterns = [
            "\\b(kOmniEmuGun[A-Za-z0-9_]+)\\s*=\\s*\\(?\\s*\(number)\\s*\\)?\\s*[;,]",
            "^[ \\t]*#[ \\t]*define[ \\t]+(kOmniEmuGun[A-Za-z0-9_]+)[ \\t]+\\(?[ \\t]*\(number)",
        ]
        var constants: [String: Int] = [:]
        let whole = NSRange(source.startIndex..., in: source)
        for pattern in patterns {
            let regex = try NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
            for match in regex.matches(in: source, options: [], range: whole) {
                guard let nameRange = Range(match.range(at: 1), in: source),
                      let valueRange = Range(match.range(at: 2), in: source),
                      let value = Self.integer(String(source[valueRange])) else { continue }
                constants[String(source[nameRange])] = value
            }
        }
        return constants
    }

    private static func integer(_ text: String) -> Int? {
        let lowered = text.lowercased()
        if lowered.hasPrefix("0x") {
            return Int(lowered.dropFirst(2), radix: 16)
        }
        return Int(lowered, radix: 10)
    }

    private func headerConstant(_ name: String, in constants: [String: Int],
                                file: StaticString = #filePath, line: UInt = #line) throws -> Int {
        try XCTUnwrap(constants[name],
                      "OmniEmuGunHIDShared.h no longer defines \(name) as an integer literal; update this drift test with its new spelling",
                      file: file, line: line)
    }

    private struct USBIdentity: Hashable, CustomStringConvertible {
        let vendorID: Int
        let productID: Int

        var description: String { String(format: "%04x:%04x", vendorID, productID) }
    }

    private struct Personality {
        let name: String
        let userClass: String?
        let identity: USBIdentity?
        let locationID: Int?
    }

    /// The `IOKitPersonalities` of the DEXT's Info.plist. USB matching
    /// keys are read under both spellings IOKit uses (`VendorID` /
    /// `ProductID` on HID interfaces, `idVendor` / `idProduct` on USB
    /// devices).
    private func loadPersonalities() throws -> [Personality] {
        let url = Self.dextDirectory.appendingPathComponent("Info.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil)
        let root = try XCTUnwrap(plist as? [String: Any], "Info.plist is not a dictionary")
        let personalities = try XCTUnwrap(root["IOKitPersonalities"] as? [String: Any],
                                          "Info.plist has no IOKitPersonalities")
        return personalities.keys.sorted().compactMap { name in
            guard let entry = personalities[name] as? [String: Any] else { return nil }
            func number(_ keys: String...) -> Int? {
                keys.lazy.compactMap { (entry[$0] as? NSNumber)?.intValue }.first
            }
            var identity: USBIdentity?
            if let vendorID = number("VendorID", "idVendor"), let productID = number("ProductID", "idProduct") {
                identity = USBIdentity(vendorID: vendorID, productID: productID)
            }
            let propertyMatch = entry["IOPropertyMatch"] as? [String: Any]
            return Personality(
                name: name,
                userClass: entry["IOUserClass"] as? String,
                identity: identity,
                locationID: (propertyMatch?["LocationID"] as? NSNumber)?.intValue
            )
        }
    }

    private static let realDeviceClass = "OmniEmuGunRealDevice"
    private static let swallowClass = "OmniEmuGunHIDSwallow"

    // MARK: - Header vs GunIdentity

    func testHeaderPhysicalProductIDsMatchTheDextClaimedSet() throws {
        let header = try loadHeaderConstants()
        let gun1 = try headerConstant("kOmniEmuGunPhysicalProductIDGun1", in: header)
        let gun2 = try headerConstant("kOmniEmuGunPhysicalProductIDGun2", in: header)
        XCTAssertEqual(gun1, PhysicalGunIdentity.reaperPlayer1ProductID)
        XCTAssertEqual(gun2, PhysicalGunIdentity.reaperPlayer2ProductID)
        XCTAssertEqual(Set([gun1, gun2]), PhysicalGunIdentity.dextClaimedProductIDs)
        // The dext's slot map (gun 1 -> slot 1, gun 2 -> slot 2) and the
        // Swift player rule must name the same gun "player 1".
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: gun1), 1)
        XCTAssertEqual(PhysicalGunIdentity.reaperPlayer(forProductID: gun2), 2)
    }

    func testHeaderVirtualMouseAndStickIdentityMatch() throws {
        let header = try loadHeaderConstants()
        XCTAssertEqual(try headerConstant("kOmniEmuGunVirtualVendorID", in: header), VirtualGunIdentity.vendorID)
        XCTAssertEqual(try headerConstant("kOmniEmuGunVirtualVendorID", in: header), PhysicalGunIdentity.vendorID)
        XCTAssertEqual(try headerConstant("kOmniEmuGunVirtualMouseProductIDBase", in: header),
                       VirtualGunIdentity.mouseProductIDBase)
        XCTAssertEqual(try headerConstant("kOmniEmuGunVirtualStickProductIDBase", in: header),
                       VirtualGunIdentity.stickProductIDBase)
    }

    func testHeaderSlotsMatch() throws {
        let header = try loadHeaderConstants()
        XCTAssertEqual(VirtualGunIdentity.slots.lowerBound, 1, "dext slot numbers are 1-based")
        XCTAssertEqual(try headerConstant("kOmniEmuGunSlotCount", in: header), VirtualGunIdentity.slots.count)
    }

    func testHeaderPadIdentityMatches() throws {
        let header = try loadHeaderConstants()
        XCTAssertEqual(try headerConstant("kOmniEmuGunPadVendorID", in: header), VirtualGunIdentity.padVendorID)
        XCTAssertEqual(try headerConstant("kOmniEmuGunPadProductID", in: header), VirtualGunIdentity.padProductID)
        XCTAssertEqual(try headerConstant("kOmniEmuGunPadVersionNumber", in: header),
                       VirtualGunIdentity.deviceVersionNumber)
        XCTAssertEqual(try headerConstant("kOmniEmuGunPadFirstGamePadNumber", in: header),
                       VirtualGunIdentity.firstGamePadNumber)
    }

    func testHeaderAxisMaximumMatches() throws {
        let header = try loadHeaderConstants()
        XCTAssertEqual(try headerConstant("kOmniEmuGunVirtualAxisMax", in: header), VirtualGunIdentity.axisMaximum)
    }

    func testHeaderCalibrationReportMatches() throws {
        let header = try loadHeaderConstants()
        XCTAssertEqual(try headerConstant("kOmniEmuGunCalibrationReportID", in: header),
                       Int(VirtualGunIdentity.calibrationFeatureReportID))
        // The report OmniEmu really sends: id byte + the dext's payload.
        let report = GunAimCorrectionSyncImpl.report(for: nil)
        XCTAssertEqual(report.first, VirtualGunIdentity.calibrationFeatureReportID)
        XCTAssertEqual(report.count, try headerConstant("kOmniEmuGunCalibrationReportSizeWithID", in: header))
        XCTAssertEqual(report.count - 1, try headerConstant("kOmniEmuGunCalibrationPayloadSize", in: header))
    }

    // MARK: - Info.plist vs GunIdentity

    func testRealDevicePersonalitiesClaimExactlyTheDextClaimedGuns() throws {
        let claimed = try loadPersonalities()
            .filter { $0.userClass == Self.realDeviceClass }
            .compactMap(\.identity)
        let expected = Set(PhysicalGunIdentity.dextClaimedProductIDs.map {
            USBIdentity(vendorID: PhysicalGunIdentity.vendorID, productID: $0)
        })
        XCTAssertEqual(Set(claimed), expected)
        XCTAssertEqual(claimed.count, expected.count, "one personality per physical gun")
    }

    func testSwallowPersonalitiesCoverExactlyTheVirtualDevices() throws {
        let swallowed = try loadPersonalities()
            .filter { $0.userClass == Self.swallowClass }
            .compactMap(\.identity)
        let mouseAndStick = VirtualGunIdentity.mouseProductIDs.union(VirtualGunIdentity.stickProductIDs).map {
            USBIdentity(vendorID: VirtualGunIdentity.vendorID, productID: $0)
        }
        let pad = USBIdentity(vendorID: VirtualGunIdentity.padVendorID, productID: VirtualGunIdentity.padProductID)
        XCTAssertEqual(Set(swallowed), Set(mouseAndStick + [pad]))
        // Mouse and stick: one personality per slot each. Pads share one
        // USB identity, so there is one personality per slot for it too.
        let slotCount = VirtualGunIdentity.slots.count
        XCTAssertEqual(swallowed.filter { $0 == pad }.count, slotCount)
        XCTAssertEqual(swallowed.count, 3 * slotCount)
    }

    /// DEXT-internal agreement (header vs plist): the pads share the Xbox
    /// 360 identity, so their swallow personalities tell OmniEmu's pads
    /// from real controllers by LocationID only.
    func testPadSwallowPersonalitiesMatchTheHeaderLocationIDs() throws {
        let header = try loadHeaderConstants()
        let base = try headerConstant("kOmniEmuGunPadLocationIDBase", in: header)
        let pad = USBIdentity(vendorID: VirtualGunIdentity.padVendorID, productID: VirtualGunIdentity.padProductID)
        let locations = try loadPersonalities()
            .filter { $0.userClass == Self.swallowClass && $0.identity == pad }
            .map(\.locationID)
        XCTAssertEqual(Set(locations), Set(VirtualGunIdentity.slots.map { Optional(base + $0) }),
                       "a pad swallow personality without its LocationID would swallow real Xbox 360 pads")
    }

    func testEveryUSBMatchingPersonalityIsOneOfTheKnownKinds() throws {
        let unknown = try loadPersonalities()
            .filter { $0.identity != nil }
            .filter { $0.userClass != Self.realDeviceClass && $0.userClass != Self.swallowClass }
            .map(\.name)
        XCTAssertEqual(unknown, [], "new personality kinds need a GunIdentity entry and a drift assertion")
    }

    // MARK: - Known gaps

    /// The Swift tables are deliberately wider than the DEXT: this pins
    /// the difference so that widening or narrowing either side is a
    /// decision, not an accident. See the open questions in
    /// `PhysicalGunIdentity`.
    func testSwiftKnowsMoreGunsThanTheDextClaims() {
        let claimed = PhysicalGunIdentity.dextClaimedProductIDs
        XCTAssertEqual(PhysicalGunIdentity.rs3ReaperProductIDs.subtracting(claimed), [0x5740, 0x5741])
        XCTAssertEqual(PhysicalGunIdentity.onGunCalibrationProductIDs.subtracting(claimed),
                       [0x5740, 0x5741, 0x5742, 0x5743, 0x5752, 0x5753])
    }
}
