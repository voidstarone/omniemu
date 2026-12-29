import FileAccess
import XCTest
@testable import OmniEmu

/// The app was called Mamer; its library and settings have to survive that.
final class OldNameTakeoverTests: XCTestCase {
    private final class FakePreferences: PreferenceDomainStoring, @unchecked Sendable {
        var domains: [String: [String: Any]] = [:]
        func settings(of bundleID: String) -> [String: Any] { domains[bundleID] ?? [:] }
        func replaceSettings(of bundleID: String, with settings: [String: Any]) { domains[bundleID] = settings }
    }

    private final class FakeCredentials: CredentialAdopting, @unchecked Sendable {
        var services: [String] = []
        func adoptCredentials(from oldService: String) { services.append(oldService) }
    }

    private let fs = FakeFS(), preferences = FakePreferences(), credentials = FakeCredentials()
    private let support = "/fake-fs/home/Library/Application Support", caches = "/fake-fs/home/Library/Caches"

    private func takeover(running: String? = nil) -> OldNameTakeoverImpl {
        OldNameTakeoverImpl(files: fs, preferences: preferences, credentials: credentials, isRunning: { $0 == running })
    }

    private func seed(config: [String: Any] = [:]) throws {
        fs.addDir(support + "/Mamer")
        fs.addDir(caches + "/Mamer")
        fs.write(support + "/Mamer/favorites.json", "[\"pong\"]")
        fs.write(caches + "/Mamer/agent-metadata.json", "{}")
        let data = try PropertyListSerialization.data(fromPropertyList: config, format: .xml, options: 0)
        fs.write(support + "/Mamer/config.plist", String(decoding: data, as: UTF8.self))
        preferences.domains["com.tlee.Mamer"] = ["CabinetModeActive": true, "LibraryViewMode": "home"]
    }

    private func config() throws -> [String: Any] {
        let text = try XCTUnwrap(fs.string(atPath: support + "/OmniEmu/config.plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [String: Any])
    }

    func testMovesFoldersAndRepointsTheConfig() throws {
        try seed(config: [
            "paths": ["supportDirectory": support + "/Mamer", "cacheDirectory": "/Volumes/Big/Mamer"],
            "emulators": [["executable": support + "/Mamer/MAME/mame"], ["executable": support + "/MamerOther/x"]],
            "count": 3,
        ])
        try takeover().adoptNow()

        XCTAssertEqual(fs.string(atPath: support + "/OmniEmu/favorites.json"), "[\"pong\"]")
        XCTAssertEqual(fs.string(atPath: caches + "/OmniEmu/agent-metadata.json"), "{}")
        XCTAssertFalse(fs.fileExists(atPath: support + "/Mamer"))
        let config = try config()
        XCTAssertEqual(config["paths"] as? [String: String], [
            "supportDirectory": support + "/OmniEmu", "cacheDirectory": "/Volumes/Big/Mamer",
        ], "a folder the user chose stays where it is")
        XCTAssertEqual((config["emulators"] as? [[String: String]])?.compactMap { $0["executable"] }, [
            support + "/OmniEmu/MAME/mame", support + "/MamerOther/x",
        ])
        XCTAssertEqual(config["count"] as? Int, 3)
    }

    func testTakesSettingsOnceAndKeepsNewerOnes() throws {
        try seed()
        preferences.domains["com.tlee.Mamer.Player"] = ["filter": "crt"]
        preferences.domains["com.tlee.OmniEmu"] = ["LibraryViewMode": "grid"]
        try takeover().adoptNow()
        XCTAssertEqual(preferences.domains["com.tlee.OmniEmu"]?["LibraryViewMode"] as? String, "grid")
        XCTAssertEqual(preferences.domains["com.tlee.OmniEmu"]?["CabinetModeActive"] as? Bool, true)
        XCTAssertEqual(preferences.domains["com.tlee.OmniEmu.Player"]?["filter"] as? String, "crt")
        XCTAssertEqual(credentials.services, ["com.tlee.Mamer.metadata-sources"])

        preferences.domains["com.tlee.OmniEmu"]?["CabinetModeActive"] = nil
        try takeover().adoptNow()
        XCTAssertNil(preferences.domains["com.tlee.OmniEmu"]?["CabinetModeActive"], "a removed setting stays removed")
        XCTAssertEqual(credentials.services.count, 1)
    }

    func testMovesNothingWhileTheOldAppOrItsPlayerRuns() throws {
        try seed()
        for running in OldNameTakeoverImpl.oldBundleIDs {
            XCTAssertThrowsError(try takeover(running: running).adoptNow())
        }
        XCTAssertTrue(fs.fileExists(atPath: support + "/Mamer/config.plist"))
        XCTAssertFalse(fs.fileExists(atPath: support + "/OmniEmu"))
        XCTAssertNil(preferences.domains["com.tlee.OmniEmu"])
    }

    func testNewLibraryIsNeverReplaced() throws {
        try seed()
        fs.write(support + "/OmniEmu/favorites.json", "[]")
        fs.addDir(support + "/OmniEmu")
        try takeover().adoptNow()
        XCTAssertEqual(fs.string(atPath: support + "/OmniEmu/favorites.json"), "[]")
        XCTAssertEqual(fs.string(atPath: support + "/Mamer/favorites.json"), "[\"pong\"]")
    }

    func testFreshMacNeedsNothingEvenWithTheOldAppOpen() throws {
        try takeover(running: "com.tlee.Mamer").adoptNow()
        XCTAssertEqual(fs.paths(below: URL(fileURLWithPath: support, isDirectory: true)), [])
        XCTAssertEqual(credentials.services, [])
    }

    func testDamagedConfigMovesUntouched() throws {
        try seed()
        fs.write(support + "/Mamer/config.plist", "not a plist {{{")
        try takeover().adoptNow()
        XCTAssertEqual(fs.string(atPath: support + "/OmniEmu/config.plist"), "not a plist {{{")
    }

    func testEmulatorSettingsSetAsideAreStillFound() throws {
        try seed()
        fs.write(support + "/PCSX2/inis/PCSX2.ini.mamer-usb-backup", "[USB1]")
        try takeover().adoptNow()
        XCTAssertEqual(fs.string(atPath: support + "/PCSX2/inis/PCSX2.ini.omniemu-usb-backup"), "[USB1]")
        XCTAssertFalse(fs.fileExists(atPath: support + "/PCSX2/inis/PCSX2.ini.mamer-usb-backup"))
    }

    // MARK: - The launch

    private struct FakeAdopter: OldDataAdopting {
        var error: OldNameTakeoverError?
        func adopt() async throws { if let error { throw error } }
    }

    private final class FakeNotice: OldDataFailureNotifying {
        var errors: [Error] = []
        func show(_ error: Error) { errors.append(error) }
    }

    @MainActor
    func testLaunchStopsOnlyWhenTheTakeoverFails() async {
        let notice = FakeNotice(), app = FakeQuitter()
        let goesOn = await OldDataTakeoverStep(adopter: FakeAdopter(), notice: notice, app: app).takeOver()
        XCTAssertTrue(goesOn)
        XCTAssertEqual(app.quits, 0)

        let failing = FakeAdopter(error: .oldAppIsRunning)
        let stops = await OldDataTakeoverStep(adopter: failing, notice: notice, app: app).takeOver()
        XCTAssertFalse(stops)
        XCTAssertEqual(notice.errors.count, 1)
        XCTAssertEqual(app.quits, 1)
    }
}
