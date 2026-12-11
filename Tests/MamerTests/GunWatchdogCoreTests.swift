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

    func testGunwarpExecutableMatchesNameNotSubstring() {
        XCTAssertTrue(GunWatchdogCore.isGunwarpExecutable("gunwarp"))
        XCTAssertTrue(GunWatchdogCore.isGunwarpExecutable("./gunwarp"))
        XCTAssertTrue(GunWatchdogCore.isGunwarpExecutable("/private/tmp/gunwarp3"))
        XCTAssertTrue(GunWatchdogCore.isGunwarpExecutable("/private/tmp/gunwarp12"))
        // Other executables that merely contain the word.
        XCTAssertFalse(GunWatchdogCore.isGunwarpExecutable("/usr/local/bin/gunwarp-editor"))
        XCTAssertFalse(GunWatchdogCore.isGunwarpExecutable("/private/tmp/gunwarp3.c"))
        XCTAssertFalse(GunWatchdogCore.isGunwarpExecutable("/private/tmp/notgunwarp"))
        XCTAssertFalse(GunWatchdogCore.isGunwarpExecutable("/private/tmp/gunwarp/vim"))
        XCTAssertFalse(GunWatchdogCore.isGunwarpExecutable(""))
    }

    /// Regression: `pgrep -f gunwarp` matched any process whose arguments
    /// contained the substring; only the gunwarp executables may die.
    func testGunwarpPIDsOnlyMatchesGunwarpExecutables() {
        let listing = """
            1 /sbin/launchd
          412 /private/tmp/gunwarp3
          413 ./gunwarp
          500 /usr/bin/vim
          501 /Applications/Some App.app/Contents/MacOS/gunwarp viewer
          502 /Applications/Some App.app/Contents/MacOS/gunwarp2
          600 /private/tmp/gunwarp
        garbage line

        """
        XCTAssertEqual(GunWatchdogCore.gunwarpPIDs(processList: listing, excluding: 600), [412, 413, 502])
        XCTAssertEqual(GunWatchdogCore.gunwarpPIDs(processList: "", excluding: 1), [])
    }

    func testProcessListArgumentsAskForPIDAndExecutableOnly() {
        // comm, not command/args: the arguments must never reach the matcher.
        XCTAssertEqual(GunWatchdogCore.processListArguments, ["-axo", "pid=,comm="])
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
