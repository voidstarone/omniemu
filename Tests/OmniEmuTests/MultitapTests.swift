import XCTest
@testable import OmniEmu

@MainActor
final class MultitapTests: XCTestCase {
    private func players(_ count: Int, _ console: String) -> [PlayerPad] {
        (1...count).map { TestPads.player($0, TestPads.dualSense, index: $0 - 1, console: console) }
    }

    private func value(_ key: String, _ section: String, _ text: String) -> [String] {
        (INISectionEditor.body(ofSection: section, in: text) ?? []).compactMap {
            $0.hasPrefix("\(key) = ") ? String($0.dropFirst(key.count + 3)) : nil
        }
    }

    // MARK: - When it is plugged in

    func testPlugsInOnlyForAThirdPlayer() {
        func state(
            _ policy: MultitapPolicy, _ choice: MultitapChoice?, players: [Int] = [1, 2, 3],
            supported: Bool? = nil, gun: Bool = false
        ) -> MultitapState {
            policy.state(choice: choice, players: players, isSupported: supported, isLightGun: gun)
        }
        XCTAssertEqual(state(.whenNeeded, nil), .plugged)
        XCTAssertEqual(state(.whenNeeded, nil, players: [1, 2]), .usersOwn)
        XCTAssertEqual(state(.whenNeeded, .on, players: [1, 2]), .usersOwn)
        XCTAssertEqual(state(.whenNeeded, .off), .unplugged)
        XCTAssertEqual(state(.whenNeeded, .automatic, gun: true), .usersOwn)
        XCTAssertEqual(state(.whenSupported, nil), .usersOwn)
        XCTAssertEqual(state(.whenSupported, nil, supported: true), .plugged)
        XCTAssertEqual(state(.whenSupported, .on, supported: false), .plugged)
        XCTAssertEqual(state(.onRequest, nil, supported: true), .usersOwn)
        XCTAssertEqual(state(.onRequest, .on), .plugged)
    }

    func testAGameInheritsTheSystemsChoiceUntilItHasItsOwn() {
        let paths = AppPaths(supportDirectory: URL(fileURLWithPath: "/support"), cacheDirectory: URL(fileURLWithPath: "/cache"))
        let fs = FakeFS()
        let store = PadLayoutStore(paths: paths, fs: fs)
        let console = PadLayoutScope.console(key: "ps2"), game = PadLayoutScope.game(id: "pcsx2:g", consoleKey: "ps2")
        XCTAssertNil(store.multitap(for: game))
        store.setMultitap(.off, for: console)
        XCTAssertEqual(store.multitap(for: game), .off)
        store.setMultitap(.on, for: game)
        XCTAssertTrue(store.hasChanges(for: game))
        XCTAssertEqual(PadLayoutStore(paths: paths, fs: fs).multitap(for: game), .on)
        XCTAssertEqual(store.multitap(for: console), .off)
        store.setMultitap(.off, for: game)
        XCTAssertFalse(store.hasChanges(for: game))
    }

    func testEverySystemHasRoomForItsPlayers() {
        func count(_ id: String, _ console: String) -> Int? { PadEmulator.emulator(id: id, consoleKey: console)?.playerCount }
        XCTAssertEqual(count(BackendID.mame, "arcade"), 8)
        XCTAssertEqual(count(BackendID.duckStation, "psx"), 8)
        XCTAssertEqual(count(BackendID.pcsx2, "ps2"), 8)
        XCTAssertEqual(count(BackendID.rpcs3, "ps3"), 7)
        for console in ["nes", "snes", "n64", "genesis", "saturn", "pce"] {
            XCTAssertEqual(count(BackendID.retroArch, console), 4, console)
        }
        for (console, players) in [
            "psx": 8, "ps2": 8, "ps3": 7, "arcade": 8, "genesis": 8, "segacd": 8, "saturn": 12, "snes": 5, "pce": 5, "pcenginecd": 5, "a5200": 2, "lynx": 1, "nds": 1, "wiiu": 5, "xbox360": 4,
            "nes": 4, "n64": 4, "dreamcast": 4, "gamecube": 4, "wii": 4, "xbox": 4, "ps4": 4,
        ] {
            XCTAssertEqual(count(BackendID.libretro, console), players, console)
        }
        for system in LibretroSystem.all {
            let policy = PadEmulator.emulator(id: BackendID.libretro, consoleKey: system.console.key)?.multitaps[system.console.key]
            XCTAssertEqual(policy != nil, !system.multitaps.isEmpty, system.console.key)
        }
    }

    // MARK: - PlayStation

    func testPlayersFillTheFirstMultitapThenTheSecond() {
        XCTAssertEqual((1...8).map { PlayStationMultitap.pad(forPlayer: $0, .plugged) }, [1, 3, 4, 5, 2, 6, 7, 8])
        XCTAssertEqual((1...3).map { PlayStationMultitap.pad(forPlayer: $0, .usersOwn) }, [1, 2, nil])
    }

    func testDuckStationDatabaseTellsWhichDiscsTakeAMultitap() {
        let text = """
        SLUS-00001:
          name: "A"
          metadata:
            multitap: true
        SLUS-00002:
          metadata:
            multitap: false
        SLUS-00003:
          name: "C"
        """
        XCTAssertEqual(DuckStationGameDB.parseMultitap(from: text), ["SLUS-00001": true, "SLUS-00002": false])
    }

    func testDuckStationPlugsMultitapsIn() {
        func text(_ count: Int, _ state: MultitapState) -> String {
            DuckStationPadConfig.sections(
                players: players(count, "psx"), globalSettings: "[ControllerPorts]\nMultitapMode = Port2Only\n", multitap: state
            ).joined(separator: "\n\n")
        }
        let four = text(4, .plugged)
        XCTAssertEqual(value("MultitapMode", "ControllerPorts", four), ["Port1Only"])
        for pad in [1, 3, 4, 5] { XCTAssertEqual(value("Cross", "Pad\(pad)", four).count, 1, "\(pad)") }
        XCTAssertNil(INISectionEditor.body(ofSection: "Pad2", in: four))
        let eight = text(8, .plugged)
        XCTAssertEqual(value("MultitapMode", "ControllerPorts", eight), ["BothPorts"])
        for pad in 1...8 { XCTAssertEqual(value("Cross", "Pad\(pad)", eight).count, 1, "\(pad)") }
        XCTAssertEqual(value("MultitapMode", "ControllerPorts", text(3, .unplugged)), ["Disabled"])
        XCTAssertEqual(value("MultitapMode", "ControllerPorts", text(2, .usersOwn)), ["Port2Only"])
    }

    func testPCSX2PlugsMultitapsInThroughTheGamesSettings() throws {
        let fs = FakeFS()
        fs.write("/pcsx2/inis/PCSX2.ini", "[Pad]\nMultitapPort1 = false\n\n[Pad1]\nType = DualShock2\n")
        let writer = PCSX2PadConfigWriter(root: URL(fileURLWithPath: "/pcsx2"), fileSystem: fs)
        _ = writer.installForLaunch(serial: nil, players: players(6, "ps2"), multitap: .plugged)
        for url in [writer.gameConfigURL, writer.profileURL] {
            let text = try XCTUnwrap(fs.string(atPath: url.path))
            XCTAssertEqual(value("MultitapPort1", "Pad", text), ["true"], url.path)
            XCTAssertEqual(value("MultitapPort2", "Pad", text), ["true"], url.path)
        }
        let profile = try XCTUnwrap(fs.string(atPath: writer.profileURL.path))
        // Player 2 is on 1B, player 5 on 2A.
        XCTAssertEqual(value("Cross", "Pad3", profile), ["SDL-1/FaceSouth"])
        XCTAssertEqual(value("Cross", "Pad2", profile), ["SDL-4/FaceSouth"])
        XCTAssertEqual(value("Cross", "Pad6", profile), ["SDL-5/FaceSouth"])
    }

    // MARK: - Others

    func testRPCS3TakesSevenPlayers() {
        let profile = RPCS3PadProfiles.applying(players(7, "ps3"), to: "")
        for player in 1...7 { XCTAssertTrue(profile.contains("Player \(player) Input:"), "\(player)") }
    }

    /// Keys 5 to 8 are coins, not start buttons.
    func testMAMEGivesLaterPlayersPadsButNoKeys() throws {
        let ports = MAMEPadPorts(players: players(8, "arcade"))
        let none = MAMEInputAlternatives(items: [])
        let start5 = try XCTUnwrap(ports.sequence(forPort: "START5", besides: none))
        XCTAssertTrue(start5.contains("JOYCODE_5_"))
        XCTAssertFalse(start5.contains("KEYCODE"))
        XCTAssertTrue(try XCTUnwrap(ports.sequence(forPort: "START4", besides: none)).contains("KEYCODE_4"))
        XCTAssertTrue(try XCTUnwrap(ports.sequence(forPort: "P8_BUTTON1", besides: none)).contains("JOYCODE_8_"))
    }

    func testRetroArchCoresGetTheirMultitaps() throws {
        func files(_ console: String, core: String, library: String, _ state: MultitapState) throws -> (RetroArchConfigText, RetroArchConfigText?) {
            let fs = FakeFS()
            fs.write("/ra/retroarch.cfg", "")
            let config = RetroArchPadConfig(
                settingsFile: URL(fileURLWithPath: "/ra/retroarch.cfg"), launchDirectory: URL(fileURLWithPath: "/launch"),
                fileSystem: fs, systemPads: NoPads()
            )
            let game = GameDefinition(
                shortName: "g", title: "G", year: nil, publisher: nil, systemKey: "retroarch:\(console)",
                systemTitle: console, emulatorID: BackendID.retroArch, mediaURL: URL(fileURLWithPath: "/roms/g.bin"),
                consoleKey: console, launchHints: ["core": "/cores/\(core)_libretro.dylib"]
            )
            _ = config.installForLaunch(of: game, players: players(4, console), arguments: [], multitap: state)
            let remap = try XCTUnwrap(fs.string(atPath: "/launch/remaps/\(library)/\(library).rmp"))
            return (RetroArchConfigText(remap), fs.string(atPath: "/launch/core-options.cfg").map { RetroArchConfigText($0) })
        }
        let snes = try files("snes", core: "snes9x", library: "Snes9x", .plugged).0
        XCTAssertEqual(snes["input_libretro_device_p1"], "1")
        XCTAssertEqual(snes["input_libretro_device_p2"], "257")
        XCTAssertNotNil(snes["input_player4_btn_a"])
        XCTAssertEqual(try files("snes", core: "snes9x", library: "Snes9x", .usersOwn).0["input_libretro_device_p2"], "1")
        let genesis = try files("genesis", core: "genesis_plus_gx", library: "Genesis Plus GX", .plugged).0
        XCTAssertEqual(genesis["input_libretro_device_p1"], "\(0x601)")
        XCTAssertEqual(try files("snes", core: "ares", library: "ares", .plugged).0["input_libretro_device_p2"], "257")
        XCTAssertEqual(try files("genesis", core: "ares", library: "ares", .plugged).0["input_libretro_device_p1"], "\(0x601)")
        let pico = try files("genesis", core: "picodrive", library: "PicoDrive", .plugged).1
        XCTAssertEqual(pico?["picodrive_input1"], "team player")
        let saturn = try files("saturn", core: "mednafen_saturn", library: "Beetle Saturn", .plugged).1
        XCTAssertEqual(saturn?["beetle_saturn_multitap_port1"], "enabled")
    }
}
