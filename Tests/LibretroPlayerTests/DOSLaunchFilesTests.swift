import FileAccess
import GameContents
import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class DOSLaunchFilesTests: XCTestCase {
    private struct Zips: ZipDirectoryReading {
        var members: [String: [String]]
        func members(ofArchive url: URL) -> [ZipMember]? {
            members[url.path]?.map { ZipMember(path: $0.split(separator: "/").map(String.init), size: 1, crc32: 0) }
        }
    }

    private let fs = FakeFS()

    private func start(_ game: String, zips: [String: [String]] = [:]) throws -> (playlist: String?, note: String?) {
        let folder = URL(fileURLWithPath: "/tmp/launch", isDirectory: true)
        fs.addDir(folder.path)
        let maker = LaunchFileKind.dosDrive.maker(disk: fs, archives: Zips(members: zips))
        let file = try maker.write(
            for: URL(fileURLWithPath: game), saves: URL(fileURLWithPath: "/saves", isDirectory: true), to: folder
        )
        return (fs.string(atPath: file.path), fs.string(atPath: "/tmp/launch/start/AUTOBOOT.DBP"))
    }

    func testStartsTheProgramOfAZippedGameWithoutUnpackingIt() throws {
        fs.addFile("/games/gta8.zip")
        let (playlist, note) = try start("/games/gta8.zip", zips: ["/games/gta8.zip": ["GTA8/GTA.BAT", "GTA8/GTADOS/K.EXE"]])
        XCTAssertEqual(playlist, "#EXT-DOSBOX-PURE-OVERLAY\n/games/gta8.zip\n#EXT-DOSBOX-PURE-OVERLAY\n/tmp/launch/start\n")
        XCTAssertEqual(note, "C:\\GTA8\\GTA.BAT\r\n")
        // The core names what the game changes after it.
        XCTAssertTrue(fs.fileExists(atPath: "/tmp/launch/gta8.m3u"))
    }

    func testStartsTheProgramOfAFolder() throws {
        fs.addDir("/games")
        fs.addDir("/games/Keen 1.5")
        fs.addFile("/games/Keen 1.5/KEEN.EXE")
        XCTAssertEqual(try start("/games/Keen 1.5").note, "C:\\KEEN.EXE\r\n")
        XCTAssertTrue(fs.fileExists(atPath: "/tmp/launch/Keen 1.5.m3u"), "all of its name")
    }

    func testStartsTheInstalledGameOnceItsInstallerHasRun() throws {
        fs.addFile("/games/doom19s.zip")
        var zips = ["/games/doom19s.zip": ["INSTALL.BAT", "DOOM.DAT"]]
        XCTAssertEqual(try start("/games/doom19s.zip", zips: zips).note, "C:\\INSTALL.BAT\r\n")
        zips["/saves/doom19s.pure.zip"] = ["DOOMS/DOOM.EXE", "DOOMS/DOOM1.WAD", "DOOMS/SETUP.EXE"]
        XCTAssertEqual(try start("/games/doom19s.zip", zips: zips).note, "C:\\DOOMS\\DOOM.EXE\r\n")
    }

    func testWhatAGameChangesDoesNotConfuseIt() throws {
        fs.addFile("/games/duke.zip")
        let zips = [
            "/games/duke.zip": ["DUKE.EXE", "SETUP.EXE", "DUKE.CFG"],
            "/saves/duke.pure.zip": ["duke.exe", "DUKE.CFG", "GAME0.SAV"],
        ]
        XCTAssertEqual(try start("/games/duke.zip", zips: zips).note, "C:\\DUKE.EXE\r\n")
    }

    func testLeavesTheChoiceToTheCoreWhereItIsNotClear() throws {
        fs.addFile("/games/two.zip")
        let (playlist, note) = try start("/games/two.zip", zips: ["/games/two.zip": ["ONE.EXE", "OTHER.EXE"]])
        XCTAssertEqual(playlist, "#EXT-DOSBOX-PURE-OVERLAY\n/games/two.zip\n")
        XCTAssertNil(note)
    }

    func testLeavesNamesDOSCannotHaveToTheCore() throws {
        fs.addFile("/games/long.zip")
        XCTAssertNil(try start("/games/long.zip", zips: ["/games/long.zip": ["Long Program.exe"]]).note)
    }

    func testAMissingGameIsAnError() {
        XCTAssertThrowsError(try start("/games/none.zip"))
    }
}

final class ComputerInputTests: XCTestCase {
    func testKeysGoByPlace() {
        XCTAssertEqual(ComputerKeys.key(0), 97)
        XCTAssertEqual(ComputerKeys.key(53), 27)
        XCTAssertEqual(ComputerKeys.key(48), 9)
        XCTAssertEqual(ComputerKeys.key(122), 282)
        XCTAssertNil(ComputerKeys.key(55), "Command is the player's")
        XCTAssertEqual(ComputerKeys.modifiers(of: [304, 307, 97]), 0x01 | 0x04)
    }

    func testTheMouseMovesInWholeStepsAndLosesNone() {
        var held = KeysAndMouse(mouseButtons: [1])
        var total = SIMD2<Int>()
        for _ in 0 ..< 10 {
            held.motion.move(x: 0.5, y: -1.25)
            held.motion.nextFrame()
            let input = ComputerInput(held)
            total &+= SIMD2(Int(input.mouseValue(forID: 0)), Int(input.mouseValue(forID: 1)))
            XCTAssertEqual([2, 3, 6].map(input.mouseValue), [0, 1, 0])
        }
        XCTAssertEqual(total, SIMD2(5, -12))
        held.motion.nextFrame()
        XCTAssertEqual(ComputerInput(held).mouseValue(forID: 0), 0)
    }

    func testAComputersKeyboardStandsInForNoPad() {
        func seats(_ role: KeyboardRole) -> [Bool] {
            DeviceSeating(playerCount: 2, gamepads: [], choices: [:], layouts: [], keyboard: role).seats.map { $0.keyboard != nil }
        }
        XCTAssertEqual(seats(.gamepad), [true, false])
        XCTAssertEqual(seats(.computer), [false, false])
        let devices = PlayerDevices(players: [.init(number: 1)], keyboard: .computer)
        XCTAssertEqual(devices.options(for: 1), [nil, .keyboard], "it is always there")
        XCTAssertEqual(devices.options(for: 2), [nil, InputDevice.none])
    }

    func testTheMacsOwnKeyboardComesFirstAndGunsLast() {
        typealias Candidate = ComputerKeyboard.Candidate
        let own = Candidate(name: "Apple Internal Keyboard / Trackpad", isBuiltIn: true, isKeyboard: true, vendorID: 0, productID: 0)
        let trackpad = Candidate(name: "Apple Internal Keyboard / Trackpad", isBuiltIn: true, isKeyboard: false, vendorID: 0, productID: 0)
        let magic = Candidate(name: "Magic Keyboard", isKeyboard: true, vendorID: 76, productID: 1)
        let gun = [true, false].map { Candidate(name: "A Gun", isKeyboard: $0, vendorID: 9, productID: 9) }
        XCTAssertEqual(ComputerKeyboard(among: gun + [magic, trackpad, own]), .builtIn)
        XCTAssertEqual(ComputerKeyboard(among: gun + [magic]), .external("Magic Keyboard"))
        XCTAssertEqual(ComputerKeyboard(among: gun), .external("A Gun"), "a receiver for a mouse and a keyboard looks the same")
        XCTAssertNil(ComputerKeyboard(among: [trackpad]))
    }

    func testOptions() throws {
        let support = URL(fileURLWithPath: "/s", isDirectory: true)
        let base = ["--core", "/c.dylib", "--game", "/g.zip"]
        let plain = try PlayerOptions(arguments: base, support: support)
        XCTAssertEqual(plain.keyboard, .gamepad)
        XCTAssertNil(plain.launchFiles)
        let dos = try PlayerOptions(arguments: base + ["--keyboard", "computer", "--launch-files", "dos-drive", "--state-support", "while-playing", "--speed-control", "dosbox-pure"], support: support)
        XCTAssertEqual(dos.speedControl?.coreOptions(for: .automatic), ["dosbox_pure_cycles": "auto", "dosbox_pure_cycles_max": "60000"])
        XCTAssertEqual(dos.stateSupport, .whilePlaying)
        XCTAssertEqual(dos.keyboard, .computer)
        XCTAssertEqual(dos.launchFiles, .dosDrive)
        XCTAssertThrowsError(try PlayerOptions(arguments: base + ["--keyboard", "piano"], support: support))
        XCTAssertThrowsError(try PlayerOptions(arguments: base + ["--state-support", "maybe"], support: support))
    }
}
