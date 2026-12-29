import XCTest
@testable import mamer

final class ConsoleEmulatorSelectionTests: XCTestCase {
    private func emulator(_ id: String, _ directories: MediaDirectoryConfig...) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: id.uppercased(), executable: "/x", mediaDirectories: directories)
    }

    private var emulators: [EmulatorConfig] {
        [
            emulator(BackendID.duckStation),
            emulator(BackendID.pcsx2),
            emulator(BackendID.mame),
            emulator(BackendID.retroArch, MediaDirectoryConfig(path: "/playlists")),
            emulator(BackendID.libretro, MediaDirectoryConfig(path: "/mixed")),
        ]
    }

    private let platforms = [
        PlatformConfig(key: "psx", gameDirectories: ["/ps1"], artworkDirectories: ["/covers"]),
        PlatformConfig(key: "ps2", gameDirectories: ["/ps2"]),
        PlatformConfig(key: "arcade", gameDirectories: ["/sets"]),
        PlatformConfig(key: "genesis", gameDirectories: ["/md"]),
        PlatformConfig(key: "n64", gameDirectories: ["/n64"]),
        PlatformConfig(key: "c64", gameDirectories: ["/c64"]),
    ]

    private func selection(_ picks: [String: String]) -> ConsoleEmulatorSelection {
        ConsoleEmulatorSelection(picks: picks, emulators: emulators, platforms: platforms)
    }

    private func folders(_ picks: [String: String], _ id: String) throws -> [MediaDirectoryConfig] {
        let config = try XCTUnwrap(emulators.first { $0.id == id })
        return selection(picks).addingPlatformFolders(to: config).mediaDirectories
    }

    /// Emulators the user installed, without the built-in player.
    private func installedOnly(_ picks: [String: String] = [:]) -> ConsoleEmulatorSelection {
        ConsoleEmulatorSelection(picks: picks, emulators: emulators.filter { $0.id != BackendID.libretro }, platforms: platforms)
    }

    func testTheBuiltInPlayerRunsWhatItCanAndOthersTheRest() throws {
        XCTAssertEqual(try folders([:], BackendID.duckStation), [])
        XCTAssertEqual(try folders([:], BackendID.mame), [MediaDirectoryConfig(path: "/c64", group: "c64")])
        XCTAssertEqual(try folders([:], BackendID.libretro).map(\.group), ["psx", "ps2", "arcade", "genesis", "n64", nil])
        XCTAssertEqual(try folders([:], BackendID.retroArch).map(\.path), ["/playlists"])
        XCTAssertEqual(selection([:]).runnablePlatforms.map(\.key), ["psx", "ps2", "arcade", "genesis", "n64", "c64"])
    }

    func testEveryConsoleOfTheBuiltInPlayerIsItsByDefault() {
        let all = EmulatorBackend.all.map { emulator($0.id) }
        let selection = ConsoleEmulatorSelection(picks: [:], emulators: all)
        for system in LibretroSystem.all {
            XCTAssertEqual(selection.emulatorID(for: system.console.key), BackendID.libretro, system.console.key)
        }
        XCTAssertEqual(selection.emulatorID(for: "dos"), BackendID.dosboxStaging)
        XCTAssertEqual(Set(selection.consoleKeys(runBy: BackendID.libretro)), Set(LibretroSystem.all.map(\.console.key)))
    }

    func testWithoutTheBuiltInPlayerInstalledEmulatorsRunTheirConsoles() {
        let selection = installedOnly()
        XCTAssertEqual(selection.emulatorID(for: "psx"), BackendID.duckStation)
        XCTAssertEqual(selection.emulatorID(for: "ps2"), BackendID.pcsx2)
        XCTAssertEqual(selection.emulatorID(for: "arcade"), BackendID.mame)
        XCTAssertNil(selection.emulatorID(for: "n64"))
    }

    func testAnExplicitPickWinsOverTheBuiltInPlayer() {
        let picks = ["psx": BackendID.duckStation, "ps2": BackendID.libretro, "arcade": BackendID.mame]
        let selection = selection(picks)
        XCTAssertEqual(selection.picks, picks)
        for (console, id) in picks { XCTAssertEqual(selection.emulatorID(for: console), id) }
        XCTAssertEqual(selection.consoleKeys(runBy: BackendID.duckStation), ["psx"])
        XCTAssertFalse(selection.consoleKeys(runBy: BackendID.libretro).contains("arcade"))
    }

    func testAPickMovesTheFolders() throws {
        let picks = ["psx": BackendID.libretro, "genesis": BackendID.mame]
        XCTAssertEqual(try folders(picks, BackendID.duckStation), [])
        XCTAssertEqual(try folders(picks, BackendID.libretro).first, MediaDirectoryConfig(path: "/ps1", group: "psx"))
        XCTAssertTrue(try folders(picks, BackendID.mame).contains(MediaDirectoryConfig(path: "/md", group: "megadriv")))
    }

    func testArtworkFollowsTheEmulatorsThatListThePlatform() {
        func artwork(_ picks: [String: String]) -> [String] {
            emulators.filter { selection(picks).addingPlatformFolders(to: $0).artworkDirectories == ["/covers"] }.map(\.id)
        }
        // Without a pick every emulator may list games of a console.
        XCTAssertEqual(artwork([:]), [BackendID.duckStation, BackendID.retroArch, BackendID.libretro])
        XCTAssertEqual(artwork(["psx": BackendID.libretro]), [BackendID.libretro])
    }

    func testNothingChangesWithoutPicks() {
        let selection = ConsoleEmulatorSelection(picks: [:], emulators: emulators)
        XCTAssertTrue(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertEqual(selection.pickedConsoles(for: BackendID.libretro), [])
        XCTAssertEqual(selection.fingerprint, 0)
        let disc = URL(fileURLWithPath: "/d/a.chd")
        XCTAssertEqual(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.duckStation), .add)
        XCTAssertEqual(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.libretro), .add)
    }

    func testAPickMovesTheConsole() {
        let selection = selection(["psx": BackendID.libretro, "psp": BackendID.libretro])
        XCTAssertFalse(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertTrue(selection.lists(consoleKey: "ps2", emulatorID: BackendID.pcsx2))
        XCTAssertEqual(selection.pickedConsoles(for: BackendID.libretro), [
            PickedConsole(key: "psp", sourceEmulatorIDs: []),
            PickedConsole(key: "psx", sourceEmulatorIDs: [BackendID.duckStation]),
        ])
        let disc = URL(fileURLWithPath: "/d/a.chd")
        XCTAssertNil(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.duckStation))
        XCTAssertEqual(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.libretro), .add)
    }

    func testFingerprintFollowsPicksAndFolders() {
        let prints = [
            selection([:]).fingerprint,
            selection(["psx": BackendID.libretro]).fingerprint,
            ConsoleEmulatorSelection(picks: [:], emulators: emulators, platforms: Array(platforms.prefix(2))).fingerprint,
        ]
        XCTAssertEqual(Set(prints).count, 3)
        XCTAssertEqual(selection([:]).fingerprint, prints[0])
    }

    func testPicksThatCannotHoldAreIgnored() {
        XCTAssertEqual(selection(["psx": BackendID.dolphin, "nope": BackendID.libretro]).picks, [:])
        let withoutPlayer = ConsoleEmulatorSelection(picks: ["psx": BackendID.libretro], emulators: [emulators[0]])
        XCTAssertEqual(withoutPlayer.emulatorID(for: "psx"), BackendID.duckStation)
    }

    /// The selection knows emulators by their descriptors alone, so one
    /// nobody has heard of takes part like any other.
    func testANewEmulatorNeedsOnlyItsDescriptor() {
        let jaguar = ConsoleCatalog.Console(key: "jaguar", title: "Atari Jaguar")
        let brandNew = EmulatorBackend(
            id: "brand-new",
            displayName: "Brand New",
            makeProvider: { _, _ in nil },
            consoles: [DuckStationProvider.console, jaguar],
            optionalConsoles: [EmulatorBackend.OptionalConsole(console: PCSX2Provider.console, imports: MediaImportRule(extensions: ["iso"]))]
        )
        let selection = ConsoleEmulatorSelection(
            picks: ["psx": "brand-new", "ps2": "brand-new"],
            emulators: emulators + [emulator("brand-new")],
            platforms: platforms,
            backends: EmulatorBackend.all + [brandNew]
        )
        XCTAssertFalse(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertFalse(selection.lists(consoleKey: "ps2", emulatorID: BackendID.pcsx2))
        XCTAssertEqual(
            selection.addingPlatformFolders(to: emulator("brand-new")).mediaDirectories.map(\.path),
            ["/ps1", "/ps2"]
        )
        XCTAssertEqual(
            selection.importAction(for: URL(fileURLWithPath: "/a.iso"), isDirectory: false, emulatorID: "brand-new"),
            .add
        )
    }
}
