import XCTest
@testable import OmniEmu

@MainActor
final class RPCS3GunConfigTests: XCTestCase {
    private let fs = FakeFS()
    private let data = RPCS3DataDirectory(
        root: URL(fileURLWithPath: "/rpcs3", isDirectory: true), logFile: URL(fileURLWithPath: "/RPCS3.log")
    )
    private var writer: RPCS3GunConfigWriter { RPCS3GunConfigWriter(dataDirectory: data, fileSystem: fs) }

    private func add(_ path: String, _ text: String) {
        fs.addDir((path as NSString).deletingLastPathComponent)
        fs.write(path, text)
    }

    func testLaunchArgumentsNameTheWrittenFiles() throws {
        let arguments = writer.installForLaunch(serial: "BCES-01070")
        XCTAssertEqual(arguments, [
            "--config", "/rpcs3/custom_configs/omniemu_light_guns.yml", "--input-config", "OmniEmu Light Guns",
        ])
        let config = try XCTUnwrap(fs.string(atPath: writer.gameConfigURL.path))
        XCTAssertTrue(config.contains("Input/Output:\n  Camera: Fake\n  Camera type: PS Eye\n  Move: Fake\n"))
        XCTAssertTrue(fs.fileExists(atPath: "/rpcs3/input_configs/global/OmniEmu Light Guns.yml"))
    }

    func testRecommendedSettingsAreKept() throws {
        add("/rpcs3/GuiConfigs/config_database.dat",
            #"{"return_code":0,"games":{"BCES01070":{"config":"Video:\n  Write Color Buffers: true"}}}"#)
        _ = writer.installForLaunch(serial: "BCES-01070")
        let config = try XCTUnwrap(fs.string(atPath: writer.gameConfigURL.path))
        XCTAssertTrue(config.contains("Video:\n  Write Color Buffers: true\nInput/Output:"))
    }

    func testCustomSettingsWinAndOnlyMoveKeysChange() throws {
        let custom = "Input/Output:\n  Camera: \"Null\"\n  Camera ID: Default\n  Move: \"Null\"\nLog:\n  {}\n"
        add("/rpcs3/custom_configs/config_BCES01070.yml", custom)
        _ = writer.installForLaunch(serial: "BCES-01070")
        let config = try XCTUnwrap(fs.string(atPath: writer.gameConfigURL.path))
        XCTAssertTrue(config.contains(
            "Input/Output:\n  Camera ID: Default\n  Camera: Fake\n  Camera type: PS Eye\n  Move: Fake\nLog:\n  {}\n"
        ))
        XCTAssertEqual(fs.string(atPath: "/rpcs3/custom_configs/config_BCES01070.yml"), custom)
    }

    func testGunsTakeTheMoveSlotsAndTheUsersPadStays() throws {
        let own = "Player 1 Input:\n  Handler: DualSense\nPlayer 6 Input:\n  Handler: \"Null\"\n  Config:\n    R2: \"\"\nPlayer 7 Input:\n  Handler: \"Null\""
        add("/rpcs3/input_configs/active_input_configurations.yml", "Active Configurations:\n  global: Couch")
        add("/rpcs3/input_configs/global/Couch.yml", own)
        _ = writer.installForLaunch(serial: nil)
        let profile = try XCTUnwrap(fs.string(atPath: writer.inputProfileURL.path))
        XCTAssertTrue(profile.contains("Player 1 Input:\n  Handler: DualSense\nPlayer 6 Input:\n  Handler: SDL\n  Device: \"OmniEmu Gun 2 Stick 1\""))
        XCTAssertTrue(profile.contains("Player 7 Input:\n  Handler: SDL\n  Device: \"OmniEmu Gun 1 Stick 1\""))
        XCTAssertFalse(profile.contains("R2: \"\""))
        XCTAssertEqual(fs.string(atPath: "/rpcs3/input_configs/global/Couch.yml"), own)
    }

    func testStartIsFrontBarrelAndMagazineShootsOffscreen() {
        let body = RPCS3GunConfigWriter.padBody(slot: 1)
        XCTAssertTrue(body.contains("    Start: \"North\""))
        XCTAssertTrue(body.contains("    R2: \"South,West\""))
        XCTAssertTrue(body.contains("    Left Stick Left: \"LS X-,West\""))
        XCTAssertTrue(body.contains("    Analog Limiter Button: \"West\""))
        XCTAssertTrue(body.contains("    Left Stick Multiplier: 0"))
        XCTAssertTrue(body.contains("    Left Pad Squircling Factor: 0"))
    }

    func testReboundButtonsReachTheMove() {
        var bindings = RPCS3GunConfigWriter.standardLayout.bindings
        bindings["button_move"] = [.control(.north), .control(.start)]
        bindings["offscreen"] = []
        let body = RPCS3GunConfigWriter.padBody(slot: 1, layout: GunLayout(bindings: bindings))
        XCTAssertTrue(body.contains("    R1: \"North,Start\""), body.joined(separator: "\n"))
        XCTAssertTrue(body.contains("    R2: \"South\""))
        XCTAssertTrue(body.contains("    Left Stick Left: \"LS X-\""))
        XCTAssertTrue(body.contains("    Analog Limiter Button: \"\""))
    }

    func testOnlyLightGunGamesGetTheGunSetup() {
        func arguments(isLightGun: Bool, lightGuns: Bool, extra: [String] = []) -> [String] {
            RPCS3Provider.launchArguments(
                for: GameDefinition(
                    shortName: "g", title: "G", year: nil, publisher: nil, systemKey: "rpcs3:ps3",
                    systemTitle: "PlayStation 3", emulatorID: BackendID.rpcs3,
                    mediaURL: URL(fileURLWithPath: "/g.iso"), isLightGun: isLightGun
                ),
                lightGuns: lightGuns,
                config: EmulatorConfig(id: BackendID.rpcs3, displayName: "RPCS3", executable: "/rpcs3", extraArgs: extra),
                gunConfigWriter: writer
            )
        }
        // Cabinet mode asks for guns on every game; pads must survive that.
        XCTAssertEqual(arguments(isLightGun: false, lightGuns: true, extra: ["--no-gui"]), ["--no-gui", "/g.iso"])
        // RPCS3 refuses --input-config without --no-gui.
        XCTAssertEqual(arguments(isLightGun: true, lightGuns: true).first, "--no-gui")
        XCTAssertEqual(arguments(isLightGun: true, lightGuns: true, extra: ["--no-gui"]).filter { $0 == "--no-gui" }.count, 1)
        XCTAssertEqual(arguments(isLightGun: true, lightGuns: true).last, "/g.iso")
    }
}
