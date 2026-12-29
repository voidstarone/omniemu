import XCTest
@testable import OmniEmu

@MainActor
final class RetroArchPadTests: XCTestCase {
    private struct FakeSystemPads: SystemPads {
        var connected = [
            SystemPad(name: "Xbox Wireless Controller", family: .standard),
            SystemPad(name: "DUALSHOCK 4 Wireless Controller", family: .dualShock4),
            SystemPad(name: "DualSense Wireless Controller", family: .dualSense),
        ]
    }

    private let settingsPath = "/ra/config/retroarch.cfg"
    private let settings = """
    config_save_on_exit = "true"
    input_joypad_driver = "mfi"
    input_player1_b_btn = "nul"
    input_remapping_directory = "/ra/config/remaps"
    rgui_config_directory = "/ra/config"

    """

    private func makeFS() -> FakeFS {
        let fs = FakeFS()
        fs.write(settingsPath, settings)
        return fs
    }

    private func config(_ fs: FakeFS, pads: FakeSystemPads = FakeSystemPads()) -> RetroArchPadConfig {
        RetroArchPadConfig(
            settingsFile: URL(fileURLWithPath: settingsPath), launchDirectory: URL(fileURLWithPath: "/omniemu/launch"),
            fileSystem: fs, systemPads: pads
        )
    }

    private func game(_ console: String, core: String) -> GameDefinition {
        GameDefinition(
            shortName: "g", title: "G", year: nil, publisher: nil, systemKey: "retroarch:\(console)",
            systemTitle: console, emulatorID: BackendID.retroArch, mediaURL: URL(fileURLWithPath: "/roms/set/Game.bin"),
            consoleKey: console, launchHints: ["core": "/cores/\(core)_libretro.dylib"]
        )
    }

    private func text(_ path: String, _ fs: FakeFS) throws -> RetroArchConfigText {
        RetroArchConfigText(try XCTUnwrap(fs.string(atPath: path), path))
    }

    private let launchFile = "/omniemu/launch/launch.cfg"

    // MARK: - Core data

    func testEveryCoreHandlesEveryInputOfItsConsoles() {
        XCTAssertEqual(Set(LibretroCorePads.all.map(\.fileName)).count, LibretroCorePads.all.count)
        let retroArch = PadEmulator.all.filter { $0.id == BackendID.retroArch }
        var covered: Set<String> = []
        for core in LibretroCorePads.all {
            for (console, map) in core.consoles {
                covered.insert(console)
                XCTAssertTrue(retroArch.contains { $0.consoleKeys.contains(console) }, console)
                let controllers = ConsoleControllerCatalog.controllerKeys(forConsoleKey: console)
                let inputs = Set(controllers.flatMap(ConsoleInputCatalog.inputs(forConsoleKey:)).map(\.id))
                XCTAssertTrue(inputs.isSubset(of: map.targets.keys), "\(core.fileName) \(console): \(inputs.subtracting(map.targets.keys))")
            }
        }
        XCTAssertEqual(covered, retroArch.reduce(into: []) { $0.formUnion($1.consoleKeys) })
    }

    func testRetroPadNumbersAreLibretros() {
        XCTAssertEqual(RetroPad.a.rawValue, 8)
        XCTAssertEqual(RetroPad.r3.rawValue, 15)
        XCTAssertEqual(RetroPad.rightStickUp.rawValue, 23)
        XCTAssertEqual(Set(PadControl.allCases.map(RetroPad.init)).count, PadControl.allCases.count)
    }

    // MARK: - Launch files

    func testLayoutBecomesARemapAndThePadIsReservedByName() throws {
        let fs = makeFS()
        let players = [
            TestPads.player(1, TestPads.dualSense, console: "nes", changes: ["button_a": [.north, .leftStickUp], "button_b": [.east]]),
            TestPads.player(2, TestPads.dualShock4, console: "nes"),
        ]
        let arguments = config(fs).installForLaunch(
            of: game("nes", core: "nestopia"), players: players, arguments: ["-f", "/roms/set/Game.bin"]
        )
        XCTAssertEqual(arguments, ["--appendconfig=\(launchFile)", "-f", "/roms/set/Game.bin"])

        let remap = try text("/omniemu/launch/remaps/Nestopia/Nestopia.rmp", fs)
        XCTAssertEqual(remap["input_player1_btn_x"], "8", "north is A")
        XCTAssertEqual(remap["input_player1_btn_a"], "0", "east is B")
        XCTAssertEqual(remap["input_player1_btn_b"], "-1", "south does nothing")
        XCTAssertEqual(remap["input_player1_stk_l_y-"], "8")
        XCTAssertEqual(remap["input_player2_btn_a"], "8")
        XCTAssertNil(remap["input_player3_btn_a"])

        let launch = try text(launchFile, fs)
        XCTAssertEqual(launch["input_remapping_directory"], "/omniemu/launch/remaps")
        XCTAssertEqual(launch["config_save_on_exit"], "false")
        XCTAssertEqual(launch["input_player1_device_reservation_type"], "2")
        XCTAssertEqual(launch["input_player1_reserved_device"], "DualSense Wireless Controller")
        XCTAssertEqual(launch["input_player2_reserved_device"], "DUALSHOCK 4 Wireless Controller")
        XCTAssertEqual(launch["input_player1_r2_axis"], "+5")
        XCTAssertNil(launch["core_options_path"])
        XCTAssertEqual(fs.string(atPath: settingsPath), settings)
    }

    func testPadsOfTheSameNameAreNotReserved() throws {
        let fs = makeFS()
        var pads = FakeSystemPads()
        pads.connected.append(pads.connected[2])
        _ = config(fs, pads: pads).installForLaunch(
            of: game("nes", core: "nestopia"), players: [TestPads.player(1, TestPads.dualSense, console: "nes")], arguments: []
        )
        XCTAssertEqual(try text(launchFile, fs)["input_player1_device_reservation_type"], "0")
    }

    /// RetroArch ignores an axis with one half remapped to itself.
    func testHalfRemappedAxisIsCrossedOver() {
        let layout = RetroArchPlayerRemap(
            player: TestPads.player(1, TestPads.dualSense, console: "n64", changes: ["stick.left": [.dpadLeft], "dpad_left": [.leftStickLeft]]),
            map: LibretroCorePads.core(atPath: "/mupen64plus_next_libretro.dylib")!.consoles["n64"]!
        )
        let remaps = Dictionary(uniqueKeysWithValues: layout.remaps), settings = Dictionary(uniqueKeysWithValues: layout.settings)
        // The slot that means "right" now hears left, and does d-pad left.
        XCTAssertEqual(settings["input_player1_l_x_plus_axis"], "-0")
        XCTAssertEqual(remaps["input_player1_stk_l_x+"], "6")
        XCTAssertEqual(settings["input_player1_l_x_minus_axis"], "+0")
        XCTAssertEqual(remaps["input_player1_stk_l_x-"], "16")
        XCTAssertEqual(remaps["input_player1_btn_left"], "17")
        // The other axes stay themselves.
        XCTAssertEqual(settings["input_player1_l_y_plus_axis"], "-1")
        XCTAssertEqual(remaps["input_player1_stk_l_y+"], "18")
        XCTAssertEqual(remaps["input_player1_stk_r_y-"], "23")
    }

    func testUsersRemapStaysForEveryoneElse() throws {
        let fs = makeFS()
        fs.write("/ra/config/remaps/Snes9x/Snes9x.rmp", "input_player2_btn_a = \"3\"\n")
        fs.write("/ra/config/remaps/Snes9x/set.rmp", """
        input_libretro_device_p1 = "2"
        input_libretro_device_p2 = "257"
        input_player1_btn_a = "5"
        input_player2_btn_a = "1"
        input_player10_btn_a = "4"
        """)
        _ = config(fs).installForLaunch(
            of: game("snes", core: "snes9x"), players: [TestPads.player(1, TestPads.dualSense, console: "snes")], arguments: []
        )
        let remap = try text("/omniemu/launch/remaps/Snes9x/Snes9x.rmp", fs)
        XCTAssertEqual(remap["input_player1_btn_a"], "8")
        XCTAssertEqual(remap["input_player2_btn_a"], "1")
        XCTAssertEqual(remap["input_player10_btn_a"], "4")
        XCTAssertEqual(remap["input_libretro_device_p1"], "1", "the mouse gives way to the pad")
        XCTAssertEqual(remap["input_libretro_device_p2"], "257")
    }

    func testGenesisPadIsPluggedIntoTheCore() throws {
        let six = ConsoleControllerCatalog.sixButtonGenesisKey
        XCTAssertEqual(ConsoleControllerCatalog.controllerKeys(forConsoleKey: "genesis"), ["genesis", six])
        XCTAssertNil(ConsoleInputCatalog.defaultBindings(forConsoleKey: "genesis")["button_x"])
        let fs = makeFS()
        let players = [
            TestPads.player(1, TestPads.dualSense, console: six), TestPads.player(2, TestPads.dualShock4, console: "genesis"),
        ]
        _ = config(fs).installForLaunch(of: game("genesis", core: "genesis_plus_gx"), players: players, arguments: [])
        let remap = try text("/omniemu/launch/remaps/Genesis Plus GX/Genesis Plus GX.rmp", fs)
        XCTAssertEqual(remap["input_libretro_device_p1"], "513")
        XCTAssertEqual(remap["input_libretro_device_p2"], "257")
        XCTAssertEqual(remap["input_player1_btn_l"], "10")
        XCTAssertEqual(remap["input_player2_btn_l"], "-1")

        // PicoDrive goes by its options, on top of the user's own.
        fs.write("/ra/config/PicoDrive/PicoDrive.opt", "picodrive_region = \"US\"\npicodrive_input2 = \"3 button pad\"\n")
        _ = config(fs).installForLaunch(of: game("genesis", core: "picodrive"), players: players, arguments: [])
        let options = try text("/omniemu/launch/core-options.cfg", fs), launch = try text(launchFile, fs)
        XCTAssertEqual(options["picodrive_input1"], "6 button pad")
        XCTAssertEqual(options["picodrive_input2"], "3 button pad")
        XCTAssertEqual(options["picodrive_region"], "US")
        XCTAssertEqual(launch["global_core_options"], "true")
        XCTAssertEqual(launch["core_options_path"], "/omniemu/launch/core-options.cfg")
    }

    func testTurboSwitchesNeedTheirOptionOnlyWhileBound() {
        let map = LibretroCorePads.core(atPath: "/mednafen_pce_fast_libretro.dylib")!.consoles["pce"]!
        let bound = TestPads.player(1, TestPads.dualSense, console: "pce")
        let unbound = TestPads.player(1, TestPads.dualSense, console: "pce", changes: ["button_turbo_i": [], "button_turbo_ii": []])
        XCTAssertEqual(
            RetroArchPadConfig.options(map.options, players: [bound], over: .init())?["pce_fast_turbo_toggling"], "enabled"
        )
        XCTAssertNil(RetroArchPadConfig.options(map.options, players: [unbound], over: .init()))
    }

    // MARK: - Leaving the user's setup alone

    func testNothingChangesWithoutPadsOrAKnownCore() {
        let fs = makeFS()
        let player = TestPads.player(1, TestPads.dualSense, console: "nes")
        XCTAssertEqual(config(fs).installForLaunch(of: game("nes", core: "nestopia"), players: [], arguments: ["x"]), ["x"])
        XCTAssertEqual(config(fs).installForLaunch(of: game("nes", core: "other"), players: [player], arguments: ["x"]), ["x"])
        XCTAssertFalse(fs.fileExists(atPath: launchFile))
    }

    /// "Save Current Configuration" in RetroArch's menu during a game.
    func testSettingsSavedDuringAGameAreTakenBack() {
        let fs = makeFS()
        let config = config(fs)
        _ = config.installForLaunch(
            of: game("nes", core: "nestopia"), players: [TestPads.player(1, TestPads.dualSense, console: "nes")], arguments: []
        )
        fs.write(settingsPath, """
        config_save_on_exit = "false"
        input_joypad_driver = "mfi"
        input_player1_b_btn = "0"
        input_player1_reserved_device = "DualSense Wireless Controller"
        input_remapping_directory = "/omniemu/launch/remaps"
        rgui_config_directory = "/ra/config"
        video_fullscreen = "true"

        """)
        config.restoreSettings()
        XCTAssertEqual(fs.string(atPath: settingsPath), settings + "video_fullscreen = \"true\"\n")
    }

    func testAppendedFilesAndSettingsFileComeFromTheUsersArguments() {
        XCTAssertEqual(
            RetroArchPadConfig.appending("/m", to: ["-f", "--appendconfig", "/a|/b", "g"]), ["--appendconfig=/a|/b|/m", "-f", "g"]
        )
        XCTAssertEqual(RetroArchPadConfig.appending("/m", to: ["--appendconfig=/a", "g"]), ["--appendconfig=/a|/m", "g"])
        XCTAssertEqual(RetroArchPadConfig.settingsFile(arguments: ["-c", "/x.cfg"], home: FakeFS().homeDirectory).path, "/x.cfg")
    }

    // MARK: - Pads

    func testSystemListServesEmulatorsWithoutSDL() {
        struct Fake: PadFinder {
            func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { [TestPads.dualSense] }
        }
        let finder = PadFinderImpl(
            runner: ScriptedProcessRunner.failingToLaunch(), fs: FakeFS(), helper: URL(fileURLWithPath: "/helper"), systemPads: Fake(),
            environment: .empty
        )
        XCTAssertEqual(finder.pads(seenBy: .retroArch, executable: "/R.app/Contents/MacOS/R"), [TestPads.dualSense])
        XCTAssertEqual(finder.pads(seenBy: .pcsx2, executable: "/P.app/Contents/MacOS/P"), [])

        let pad = SystemPadFinderImpl.pad(
            vendorID: 0x054C, productID: 0x0CE6, version: 0x100, manufacturer: "Sony", product: "DualSense", serial: "AA-BB-01"
        )
        XCTAssertTrue(pad.reference.isSamePad(as: TestPads.dualSense.reference))
        XCTAssertEqual(pad.reference.family, .dualSense)
        XCTAssertFalse(pad.isGun)
        let gun = SystemPadFinderImpl.pad(
            vendorID: 0x045E, productID: 0x028E, version: GunSDLIdentity.deviceVersion,
            manufacturer: GunSDLIdentity.manufacturer, product: GunSDLIdentity.padProductName(slot: 1), serial: nil
        )
        XCTAssertTrue(gun.isGun)
    }
}
