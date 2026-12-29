import XCTest
@testable import OmniEmu

@MainActor
final class DuckStationGunConfigTests: XCTestCase {
    /// GUIDs captured from DuckStation's bundled SDL3 (`SDL_GetJoystickGUID`)
    /// on the cabinet; these pin the exact byte layout, so a drift in the
    /// algorithm or the virtual device naming breaks tests instead of aim.
    func testSdlJoystickGuidMatchesProbedDevices() {
        XCTAssertEqual(
            GunSDLIdentity.stickGuid(slot: 1),
            "0300fa81830400001160000000020000"
        )
        XCTAssertEqual(
            GunSDLIdentity.stickGuid(slot: 2),
            "0300c981830400001260000000020000"
        )
    }

    func testCrc16BuypassMatchesSdlCrc() {
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("OmniEmu OmniEmu Gun 1 Stick"), 0x81FA)
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("OmniEmu OmniEmu Gun 2 Stick"), 0x81C9)
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("123456789"), 0xBB3D)
    }

    func testIniTextBindsBothGunsAsGunCon() {
        let text = DuckStationGunConfigWriter.iniText(gun: .gunCon)
        XCTAssertTrue(text.contains(DuckStationGunConfigWriter.managedMarker))
        XCTAssertTrue(text.contains("[Pad1]\nType = GunCon"))
        XCTAssertTrue(text.contains("[Pad2]\nType = GunCon"))
        // Gun 1 aim on the slot-1 stick, absolute half-axes both directions.
        let gun1 = "SDL-0300fa81830400001160000000020000"
        XCTAssertTrue(text.contains("RelativeRight = \(gun1)/+Axis0"))
        XCTAssertTrue(text.contains("RelativeLeft = \(gun1)/-Axis0"))
        XCTAssertTrue(text.contains("RelativeDown = \(gun1)/+Axis1"))
        XCTAssertTrue(text.contains("RelativeUp = \(gun1)/-Axis1"))
        XCTAssertTrue(text.contains("Trigger = \(gun1)/Button0"))
        XCTAssertTrue(text.contains("A = \(gun1)/Button1"))
        XCTAssertTrue(text.contains("B = \(gun1)/Button3"))
        XCTAssertTrue(text.contains("ShootOffscreen = \(gun1)/Button2"))
        let gun2 = "SDL-0300c981830400001260000000020000"
        XCTAssertTrue(text.contains("Trigger = \(gun2)/Button0"))
    }

    func testIniTextBindsJustifierWithItsOwnButtons() {
        let text = DuckStationGunConfigWriter.iniText(gun: .justifier)
        let gun1 = "SDL-0300fa81830400001160000000020000"
        XCTAssertTrue(text.contains("[Pad1]\nType = Justifier\nTrigger = \(gun1)/Button0"))
        XCTAssertTrue(text.contains("[Pad2]\nType = Justifier"))
        XCTAssertTrue(text.contains("Start = \(gun1)/Button3"))
        XCTAssertTrue(text.contains("Back = \(gun1)/Button1"))
        XCTAssertTrue(text.contains("RelativeRight = \(gun1)/+Axis0"))
        XCTAssertFalse(text.contains("\nA = "))
    }

    func testReboundButtonsReachTheirGunOnly() {
        var bindings = GunLayout.standard(ConsoleGunCatalog.gunConKey).bindings
        bindings["button_a"] = [.control(.select), .control(.dpadUp)]
        bindings["button_b"] = []
        let text = DuckStationGunConfigWriter.iniText(gun: .gunCon, layouts: [1: GunLayout(bindings: bindings)])
        let gun1 = "SDL-0300fa81830400001160000000020000", gun2 = "SDL-0300c981830400001260000000020000"
        XCTAssertTrue(text.contains("\nA = \(gun1)/Button4\nA = \(gun1)/Button8\n"))
        XCTAssertFalse(text.contains("\nB = \(gun1)"))
        XCTAssertTrue(text.contains("\nB = \(gun2)/Button3"))
    }

    func testGunTypeFollowsWhatTheGameSupports() {
        XCTAssertEqual(DuckStationGunType(supportedControllers: ["DigitalController", "GunCon"]), .gunCon)
        XCTAssertEqual(DuckStationGunType(supportedControllers: ["GunCon", "Justifier"]), .gunCon)
        XCTAssertEqual(DuckStationGunType(supportedControllers: ["DigitalController", "Justifier"]), .justifier)
        XCTAssertNil(DuckStationGunType(supportedControllers: ["AnalogController"]))
        XCTAssertEqual(DuckStationGunType(supportedControllers: nil), .gunCon, "unlisted game")
    }

    func testGameWithoutGunSupportKeepsItsPad() {
        let fs = FakeFS()
        let file = directory.appendingPathComponent("SLUS-01272.ini")
        makeWriter(fs: fs).write(for: makeGame(serial: "SLUS-01272"), lightGuns: true)
        XCTAssertTrue(fs.fileExists(atPath: file.path))

        let writer = DuckStationGunConfigWriter(settingsDirectory: directory, fileSystem: fs, gunType: { _ in nil })
        writer.write(for: makeGame(serial: "SLUS-01272"), lightGuns: true)
        XCTAssertFalse(fs.fileExists(atPath: file.path))
    }

    /// DuckStation's per-game settings folder, inside the in-memory filesystem.
    private let directory = URL(fileURLWithPath: "/duckstation/gamesettings", isDirectory: true)

    private func makeWriter(fs: FakeFS) -> DuckStationGunConfigWriter {
        DuckStationGunConfigWriter(settingsDirectory: directory, fileSystem: fs)
    }

    private func makeGame(serial: String?) -> GameDefinition {
        .fixture(
            shortName: "pointblank",
            title: "Point Blank",
            emulatorID: "duckstation",
            systemKey: "duckstation:psx",
            systemTitle: "PlayStation",
            mediaPath: "/tmp/Point Blank (USA).chd",
            serial: serial
        )
    }

    func testWriteCreatesManagedFileAndDeleteRemovesIt() throws {
        let fs = FakeFS()
        let writer = makeWriter(fs: fs)
        let file = directory.appendingPathComponent("SLUS-00481.ini")

        writer.write(for: makeGame(serial: "slus-00481"), lightGuns: true)
        XCTAssertTrue(fs.fileExists(atPath: file.path))
        let written = try XCTUnwrap(fs.string(atPath: file.path))
        XCTAssertTrue(written.contains(DuckStationGunConfigWriter.managedMarker))

        writer.write(for: makeGame(serial: "slus-00481"), lightGuns: false)
        XCTAssertFalse(fs.fileExists(atPath: file.path))
    }

    func testFileFromWhenTheAppWasCalledMamerIsStillManaged() throws {
        let fs = FakeFS()
        fs.addDir(directory.path)
        let file = directory.appendingPathComponent("SLUS-00481.ini")
        fs.write(file.path, "# Managed by Mamer (DuckStation gun bindings) - do not edit.\n[Pad1]\n")
        makeWriter(fs: fs).write(for: makeGame(serial: "slus-00481"), lightGuns: false)
        XCTAssertFalse(fs.fileExists(atPath: file.path))
    }

    func testUnmanagedFileIsNeverOverwrittenOrDeleted() throws {
        let fs = FakeFS()
        fs.addDir(directory.path)
        let writer = makeWriter(fs: fs)
        let file = directory.appendingPathComponent("SLUS-00481.ini")
        fs.write(file.path, "[GPU]\nRenderer = Vulkan\n")

        writer.write(for: makeGame(serial: "SLUS-00481"), lightGuns: true)
        let afterGunWrite = try XCTUnwrap(fs.string(atPath: file.path))
        XCTAssertEqual(afterGunWrite, "[GPU]\nRenderer = Vulkan\n")

        writer.write(for: makeGame(serial: "SLUS-00481"), lightGuns: false)
        XCTAssertTrue(fs.fileExists(atPath: file.path))
    }

    func testWriteWithoutSerialDoesNothing() {
        let fs = FakeFS()

        makeWriter(fs: fs).write(for: makeGame(serial: nil), lightGuns: true)
        XCTAssertFalse(fs.fileExists(atPath: directory.path))
    }
}
