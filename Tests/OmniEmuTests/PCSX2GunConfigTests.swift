import XCTest
@testable import OmniEmu

@MainActor
final class PCSX2GunConfigTests: XCTestCase {
    private var fs: FakeFS!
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
        fs = FakeFS()
        fs.addDir("/pcsx2/inis")
        iniURL = URL(fileURLWithPath: "/pcsx2/inis/PCSX2.ini", isDirectory: false)
    }

    override func tearDownWithError() throws {
        fs = nil
        iniURL = nil
    }

    private func makeWriter() -> PCSX2GunConfigWriter {
        PCSX2GunConfigWriter(iniURL: iniURL, fileSystem: fs)
    }

    private func readIni() throws -> String {
        try XCTUnwrap(fs.string(atPath: iniURL.path))
    }

    func testGunConBodyBindsSlotPadByIndex() {
        let body = PCSX2GunConfigWriter.gunConBody(slot: 1)
        XCTAssertEqual(body.first, "Type = guncon2")
        XCTAssertTrue(body.contains("guncon2_Trigger = SDL-8/FaceSouth"))
        XCTAssertTrue(body.contains("guncon2_ShootOffscreen = SDL-8/FaceWest"))
        XCTAssertTrue(body.contains("guncon2_Recalibrate = SDL-8/FaceSouth"))
        // Pedal (side button signal, FaceEast) is the Time Crisis cover button.
        XCTAssertTrue(body.contains("guncon2_B = SDL-8/FaceEast"))
        XCTAssertTrue(body.contains("guncon2_A = SDL-8/Back"))
        XCTAssertTrue(body.contains("guncon2_Start = SDL-8/FaceNorth"))
        XCTAssertTrue(body.contains("guncon2_RelativeLeft = SDL-8/-LeftX"))
        XCTAssertTrue(body.contains("guncon2_RelativeRight = SDL-8/+LeftX"))
        XCTAssertTrue(body.contains("guncon2_RelativeUp = SDL-8/-LeftY"))
        XCTAssertTrue(body.contains("guncon2_RelativeDown = SDL-8/+LeftY"))
        XCTAssertTrue(PCSX2GunConfigWriter.gunConBody(slot: 2).contains("guncon2_Trigger = SDL-9/FaceSouth"))
    }

    func testReboundTriggerAlsoCalibrates() {
        var bindings = PCSX2GunConfigWriter.standardLayout.bindings
        bindings["trigger"] = [.control(.east)]
        bindings["button_b"] = []
        let body = PCSX2GunConfigWriter.gunConBody(slot: 1, layout: GunLayout(bindings: bindings))
        XCTAssertTrue(body.contains("guncon2_Trigger = SDL-8/FaceEast"))
        XCTAssertTrue(body.contains("guncon2_Recalibrate = SDL-8/FaceEast"))
        XCTAssertFalse(body.contains { $0.hasPrefix("guncon2_B ") })
    }

    func testInstallSetsBothPortsAndRestoreBringsOriginalsBack() throws {
        fs.write(iniURL.path, original)
        let writer = makeWriter()

        writer.install()
        var text = try readIni()
        XCTAssertTrue(text.contains("[USB1]\nType = guncon2\nguncon2_Trigger = SDL-8/FaceSouth"))
        XCTAssertTrue(text.contains("[USB2]\nType = guncon2\nguncon2_Trigger = SDL-9/FaceSouth"))
        XCTAssertTrue(text.contains("[UI]\nTheme = dark"))
        XCTAssertTrue(fs.fileExists(atPath: writer.backupURL.path))

        writer.restore()
        text = try readIni()
        XCTAssertTrue(text.contains("[USB1]\nType = Pad\nPad_subtype = 1\n"))
        XCTAssertTrue(text.contains("[USB2]\nType = None\n"))
        XCTAssertFalse(text.contains("guncon2"))
        XCTAssertFalse(fs.fileExists(atPath: writer.backupURL.path))
    }

    func testRepeatedInstallIsIdempotentAndKeepsTheUserBackup() throws {
        fs.write(iniURL.path, original)
        let writer = makeWriter()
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
        makeWriter().install()
        XCTAssertFalse(fs.fileExists(atPath: iniURL.path))
    }

    func testLaunchEnvironmentHidesNonPadGunDevices() {
        let environment = PCSX2GunConfigWriter.launchEnvironment(base: ["KEEP": "1"])
        XCTAssertEqual(environment["KEEP"], "1")
        let hidden = environment["SDL_JOYSTICK_BLACKLIST_DEVICES"] ?? ""
        XCTAssertTrue(hidden.contains("0x0483/0x6011"))
        XCTAssertTrue(hidden.contains("0x0483/0x6012"))
        XCTAssertTrue(hidden.contains("0x0483/0x5750"))
        XCTAssertFalse(hidden.contains("0x028e"))
        let merged = PCSX2GunConfigWriter.launchEnvironment(base: ["SDL_JOYSTICK_BLACKLIST_DEVICES": "0x1234/0x5678"])
        XCTAssertTrue(merged["SDL_JOYSTICK_BLACKLIST_DEVICES"]!.hasPrefix("0x1234/0x5678,0x0483/"))
    }

    func testInstallHidesGunSticksInIniAndRestoreRevealsThem() throws {
        fs.write(iniURL.path, original)
        let writer = makeWriter()
        writer.install()
        XCTAssertTrue(try readIni().contains(
            "[SDLHints]\nSDL_JOYSTICK_BLACKLIST_DEVICES = \(PCSX2GunConfigWriter.hiddenDevices)"
        ))
        writer.restore()
        XCTAssertFalse(try readIni().contains("SDL_JOYSTICK_BLACKLIST_DEVICES"))
    }

    func testUsersOwnSDLHintsSurviveInstallAndRestore() throws {
        fs.write(iniURL.path, original + """


        [SDLHints]
        SDL_JOYSTICK_THREAD = 1
        SDL_JOYSTICK_BLACKLIST_DEVICES = 0x1234/0x5678
        """)
        let writer = makeWriter()
        writer.install()
        writer.install()
        var text = try readIni()
        XCTAssertTrue(text.contains("SDL_JOYSTICK_THREAD = 1"))
        XCTAssertTrue(text.contains(
            "SDL_JOYSTICK_BLACKLIST_DEVICES = 0x1234/0x5678,\(PCSX2GunConfigWriter.hiddenDevices)"
        ))
        writer.restore()
        text = try readIni()
        XCTAssertTrue(text.contains("SDL_JOYSTICK_THREAD = 1"))
        XCTAssertTrue(text.contains("SDL_JOYSTICK_BLACKLIST_DEVICES = 0x1234/0x5678"))
        XCTAssertFalse(text.contains("0x0483"))
    }
}
