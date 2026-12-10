import XCTest
@testable import mamer

@MainActor
final class DuckStationGunConfigTests: XCTestCase {
    /// GUIDs captured from DuckStation's bundled SDL3 (`SDL_GetJoystickGUID`)
    /// on the cabinet; these pin the exact byte layout, so a drift in the
    /// algorithm or the virtual device naming breaks tests instead of aim.
    func testSdlJoystickGuidMatchesProbedDevices() {
        XCTAssertEqual(
            GunSDLIdentity.stickGuid(slot: 1),
            "0300c535830400001160000000020000"
        )
        XCTAssertEqual(
            GunSDLIdentity.stickGuid(slot: 2),
            "0300f635830400001260000000020000"
        )
    }

    func testCrc16BuypassMatchesSdlCrc() {
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("Mamer Mamer Gun 1 Stick"), 0x35C5)
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("Mamer Mamer Gun 2 Stick"), 0x35F6)
        XCTAssertEqual(GunSDLIdentity.crc16Buypass("123456789"), 0xBB3D)
    }

    func testIniTextBindsBothGunsAsGunCon() {
        let text = DuckStationGunConfigWriter.iniText
        XCTAssertTrue(text.contains(DuckStationGunConfigWriter.managedMarker))
        XCTAssertTrue(text.contains("[Pad1]\nType = GunCon"))
        XCTAssertTrue(text.contains("[Pad2]\nType = GunCon"))
        // Gun 1 aim on the slot-1 stick, absolute half-axes both directions.
        let gun1 = "SDL-0300c535830400001160000000020000"
        XCTAssertTrue(text.contains("RelativeRight = \(gun1)/+Axis0"))
        XCTAssertTrue(text.contains("RelativeLeft = \(gun1)/-Axis0"))
        XCTAssertTrue(text.contains("RelativeDown = \(gun1)/+Axis1"))
        XCTAssertTrue(text.contains("RelativeUp = \(gun1)/-Axis1"))
        XCTAssertTrue(text.contains("Trigger = \(gun1)/Button0"))
        XCTAssertTrue(text.contains("A = \(gun1)/Button1"))
        XCTAssertTrue(text.contains("B = \(gun1)/Button2"))
        XCTAssertTrue(text.contains("ShootOffscreen = \(gun1)/Button3"))
        let gun2 = "SDL-0300f635830400001260000000020000"
        XCTAssertTrue(text.contains("Trigger = \(gun2)/Button0"))
    }

    private func makeWriter(directory: URL) -> DuckStationGunConfigWriter {
        DuckStationGunConfigWriter(settingsDirectory: directory)
    }

    private func makeGame(serial: String?) -> GameDefinition {
        GameDefinition(
            shortName: "pointblank",
            title: "Point Blank",
            year: nil,
            publisher: nil,
            systemKey: "duckstation:psx",
            systemTitle: "PlayStation",
            emulatorID: "duckstation",
            mediaURL: URL(fileURLWithPath: "/tmp/Point Blank (USA).chd"),
            serial: serial
        )
    }

    func testWriteCreatesManagedFileAndDeleteRemovesIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let writer = makeWriter(directory: directory)
        let file = directory.appendingPathComponent("SLUS-00481.ini")

        writer.write(for: makeGame(serial: "slus-00481"), lightGuns: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let written = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(written.contains(DuckStationGunConfigWriter.managedMarker))

        writer.write(for: makeGame(serial: "slus-00481"), lightGuns: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testUnmanagedFileIsNeverOverwrittenOrDeleted() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let writer = makeWriter(directory: directory)
        let file = directory.appendingPathComponent("SLUS-00481.ini")
        try Data("[GPU]\nRenderer = Vulkan\n".utf8).write(to: file)

        writer.write(for: makeGame(serial: "SLUS-00481"), lightGuns: true)
        let afterGunWrite = try String(contentsOf: file, encoding: .utf8)
        XCTAssertEqual(afterGunWrite, "[GPU]\nRenderer = Vulkan\n")

        writer.write(for: makeGame(serial: "SLUS-00481"), lightGuns: false)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testWriteWithoutSerialDoesNothing() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        makeWriter(directory: directory).write(for: makeGame(serial: nil), lightGuns: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
