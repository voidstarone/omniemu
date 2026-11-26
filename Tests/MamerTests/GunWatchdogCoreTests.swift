import XCTest
import GunWatchdogLib

final class GunWatchdogCoreTests: XCTestCase {
    func testCursorControlEnabledParsesFlagContents() {
        XCTAssertTrue(GunWatchdogCore.cursorControlEnabled(flagContents: "1"))
        XCTAssertTrue(GunWatchdogCore.cursorControlEnabled(flagContents: " 1\n"))
        XCTAssertFalse(GunWatchdogCore.cursorControlEnabled(flagContents: "0"))
        XCTAssertFalse(GunWatchdogCore.cursorControlEnabled(flagContents: "garbage"))
        // Missing or unreadable flag = disabled (the safe default).
        XCTAssertFalse(GunWatchdogCore.cursorControlEnabled(flagContents: nil))
    }

    func testShouldKillGunwarpOnlyWhenDisabledOrGunAbsent() {
        // Allowed: explicitly enabled AND a gun is plugged in.
        XCTAssertFalse(GunWatchdogCore.shouldKillGunwarp(gunsPresent: true, cursorControlEnabled: true))
        // Gun unplugged: kill, even with the opt-in on.
        XCTAssertTrue(GunWatchdogCore.shouldKillGunwarp(gunsPresent: false, cursorControlEnabled: true))
        // Opt-in off: kill, even with a gun plugged in.
        XCTAssertTrue(GunWatchdogCore.shouldKillGunwarp(gunsPresent: true, cursorControlEnabled: false))
        XCTAssertTrue(GunWatchdogCore.shouldKillGunwarp(gunsPresent: false, cursorControlEnabled: false))
    }

    func testParsePIDsHandlesWhitespace() {
        XCTAssertEqual(GunWatchdogCore.parsePIDs("5101\n5102\n"), [5101, 5102])
        XCTAssertEqual(GunWatchdogCore.parsePIDs(""), [])
    }

    func testFlagStoreRoundTripsEnabledStates() throws {
        let path = NSTemporaryDirectory() + "mamer-gun-cursor-test-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: path) }

        XCTAssertNil(GunCursorFlagStore.readContents(path: path))
        XCTAssertTrue(GunCursorFlagStore.sync(enabled: true, path: path))
        XCTAssertEqual(GunCursorFlagStore.readContents(path: path), "1")
        XCTAssertTrue(GunCursorFlagStore.sync(enabled: false, path: path))
        XCTAssertEqual(GunCursorFlagStore.readContents(path: path), "0")
    }
}
