import XCTest
@testable import mamer

@MainActor
final class PCSX2GunConfigTests: XCTestCase {
    private var directory: URL!
    private var iniURL: URL!

    private let original = """
    [InputSources]
    SDL = true

    [USB1]
    Type = Pad
    Pad_subtype = 1

    [USB2]
    Type = None

    [UI]
    Theme = dark
    """

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        iniURL = directory.appendingPathComponent("PCSX2.ini")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func readIni() throws -> String {
        try String(contentsOf: iniURL, encoding: .utf8)
    }

    func testGunConBodyBindsSlotPadByIndex() {
        let body = PCSX2GunConfigWriter.gunConBody(slot: 1)
        XCTAssertEqual(body.first, "Type = guncon2")
        XCTAssertTrue(body.contains("guncon2_Trigger = SDL-8/FaceSouth"))
        XCTAssertTrue(body.contains("guncon2_ShootOffscreen = SDL-8/FaceNorth"))
        XCTAssertTrue(body.contains("guncon2_Recalibrate = SDL-8/FaceSouth"))
        // Pedal (side button signal, FaceEast) is the Time Crisis cover button.
        XCTAssertTrue(body.contains("guncon2_B = SDL-8/FaceEast"))
        XCTAssertTrue(body.contains("guncon2_A = SDL-8/FaceWest"))
        XCTAssertTrue(body.contains("guncon2_RelativeLeft = SDL-8/-LeftX"))
        XCTAssertTrue(body.contains("guncon2_RelativeRight = SDL-8/+LeftX"))
        XCTAssertTrue(body.contains("guncon2_RelativeUp = SDL-8/-LeftY"))
        XCTAssertTrue(body.contains("guncon2_RelativeDown = SDL-8/+LeftY"))
        XCTAssertTrue(PCSX2GunConfigWriter.gunConBody(slot: 2).contains("guncon2_Trigger = SDL-9/FaceSouth"))
    }

    func testInstallSetsBothPortsAndRestoreBringsOriginalsBack() throws {
        try original.write(to: iniURL, atomically: true, encoding: .utf8)
        let writer = PCSX2GunConfigWriter(iniURL: iniURL)

        writer.install()
        var text = try readIni()
        XCTAssertTrue(text.contains("[USB1]\nType = guncon2\nguncon2_Trigger = SDL-8/FaceSouth"))
        XCTAssertTrue(text.contains("[USB2]\nType = guncon2\nguncon2_Trigger = SDL-9/FaceSouth"))
        XCTAssertTrue(text.contains("[UI]\nTheme = dark"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: writer.backupURL.path))

        writer.restore()
        text = try readIni()
        XCTAssertTrue(text.contains("[USB1]\nType = Pad\nPad_subtype = 1\n"))
        XCTAssertTrue(text.contains("[USB2]\nType = None\n"))
        XCTAssertFalse(text.contains("guncon2"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.backupURL.path))
    }

    func testRepeatedInstallIsIdempotentAndKeepsTheUserBackup() throws {
        try original.write(to: iniURL, atomically: true, encoding: .utf8)
        let writer = PCSX2GunConfigWriter(iniURL: iniURL)
        writer.install()
        let once = try readIni()
        writer.install()
        XCTAssertEqual(try readIni(), once)
        writer.restore()
        let text = try readIni()
        XCTAssertTrue(text.contains("[USB1]\nType = Pad\nPad_subtype = 1\n"))
        XCTAssertFalse(text.contains("guncon2"))
    }

    func testMissingIniIsNotCreated() {
        PCSX2GunConfigWriter(iniURL: iniURL).install()
        XCTAssertFalse(FileManager.default.fileExists(atPath: iniURL.path))
    }

    func testLaunchEnvironmentHidesNonPadGunDevicesOnlyForGunSessions() {
        let gun = PCSX2GunConfigWriter.launchEnvironment(lightGuns: true, base: ["KEEP": "1"])
        XCTAssertEqual(gun["KEEP"], "1")
        let hidden = gun["SDL_JOYSTICK_BLACKLIST_DEVICES"] ?? ""
        XCTAssertTrue(hidden.contains("0x0483/0x6011"))
        XCTAssertTrue(hidden.contains("0x0483/0x6012"))
        XCTAssertTrue(hidden.contains("0x0483/0x5750"))
        XCTAssertFalse(hidden.contains("0x028e"))
        XCTAssertNil(PCSX2GunConfigWriter.launchEnvironment(lightGuns: false, base: [:])["SDL_JOYSTICK_BLACKLIST_DEVICES"])
        let merged = PCSX2GunConfigWriter.launchEnvironment(lightGuns: true, base: ["SDL_JOYSTICK_BLACKLIST_DEVICES": "0x1234/0x5678"])
        XCTAssertTrue(merged["SDL_JOYSTICK_BLACKLIST_DEVICES"]!.hasPrefix("0x1234/0x5678,0x0483/"))
    }
}
