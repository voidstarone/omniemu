import AppKit
import XCTest
@testable import mamer

final class ConsoleEmulatorSelectionTests: XCTestCase {
    private func emulator(_ id: String, _ directories: MediaDirectoryConfig...) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: id.uppercased(), executable: "/x", mediaDirectories: directories)
    }

    private var emulators: [EmulatorConfig] {
        [
            emulator(BackendID.duckStation, MediaDirectoryConfig(path: "/ps1")),
            emulator(BackendID.pcsx2, MediaDirectoryConfig(path: "/ps2")),
            emulator(BackendID.libretro, MediaDirectoryConfig(path: "/games")),
        ]
    }

    private func selection(_ picks: [String: String]) -> ConsoleEmulatorSelection {
        ConsoleEmulatorSelection(picks: picks, emulators: emulators)
    }

    func testNothingChangesWithoutPicks() {
        let selection = selection([:])
        XCTAssertTrue(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertEqual(selection.pickedConsoles(for: BackendID.libretro), [])
        XCTAssertEqual(selection.addedConsoles, [])
        XCTAssertEqual(selection.fingerprint, 0)
        let disc = URL(fileURLWithPath: "/d/a.chd")
        XCTAssertEqual(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.duckStation), .add)
        XCTAssertNil(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.libretro))
    }

    func testOffersConsolesWithMoreThanOneWayToGo() throws {
        let choices = selection([:]).choices
        XCTAssertEqual(choices.map(\.console.key), [
            "psx", "psp", "gba", "n64", "sms", "sg1000", "gamegear", "segacd", "saturn", "dreamcast",
        ])
        let psx = try XCTUnwrap(choices.first)
        XCTAssertEqual(psx.emulators.map(\.id), [BackendID.duckStation, BackendID.libretro])
        XCTAssertTrue(psx.runsUnpicked)
        XCTAssertFalse(try XCTUnwrap(choices.last).runsUnpicked)
    }

    func testAPickMovesTheConsole() {
        let selection = selection(["psx": BackendID.libretro, "psp": BackendID.libretro])
        XCTAssertFalse(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertTrue(selection.lists(consoleKey: "ps2", emulatorID: BackendID.pcsx2))
        XCTAssertEqual(selection.pickedConsoles(for: BackendID.libretro), [
            PickedConsole(key: "psp", mediaDirectories: [], sourceEmulatorIDs: []),
            PickedConsole(
                key: "psx",
                mediaDirectories: [MediaDirectoryConfig(path: "/ps1")],
                sourceEmulatorIDs: [BackendID.duckStation]
            ),
        ])
        XCTAssertEqual(selection.addedConsoles.map(\.key), ["psp"])
        let disc = URL(fileURLWithPath: "/d/a.chd")
        XCTAssertNil(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.duckStation))
        XCTAssertEqual(selection.importAction(for: disc, isDirectory: false, emulatorID: BackendID.libretro), .add)
        XCTAssertNotEqual(selection.fingerprint, 0)
    }

    func testPicksThatCannotHoldAreIgnored() {
        XCTAssertEqual(selection(["psx": BackendID.dolphin, "ps2": BackendID.libretro, "nope": BackendID.libretro]).picks, [:])
        let withoutPlayer = ConsoleEmulatorSelection(picks: ["psx": BackendID.libretro], emulators: [emulators[0]])
        XCTAssertTrue(withoutPlayer.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
    }

    /// The selection knows emulators by their descriptors alone, so one
    /// nobody has heard of takes part like any other.
    func testANewEmulatorNeedsOnlyItsDescriptor() {
        let jaguar = ConsoleCatalog.Console(key: "jaguar", title: "Atari Jaguar")
        let brandNew = EmulatorBackend(
            id: "brand-new",
            displayName: "Brand New",
            makeProvider: { _, _ in nil },
            configuredConsoles: { _, _ in [DuckStationProvider.console, jaguar] },
            optionalConsoles: [EmulatorBackend.OptionalConsole(console: PCSX2Provider.console, importExtensions: ["iso"])]
        )
        let selection = ConsoleEmulatorSelection(
            picks: ["psx": "brand-new", "ps2": "brand-new"],
            emulators: emulators + [emulator("brand-new")],
            backends: EmulatorBackend.all + [brandNew]
        )
        XCTAssertFalse(selection.lists(consoleKey: "psx", emulatorID: BackendID.duckStation))
        XCTAssertFalse(selection.lists(consoleKey: "ps2", emulatorID: BackendID.pcsx2))
        XCTAssertEqual(selection.pickedConsoles(for: "brand-new").flatMap(\.mediaDirectories).map(\.path), ["/ps2", "/ps1"])
        XCTAssertEqual(
            selection.importAction(for: URL(fileURLWithPath: "/a.iso"), isDirectory: false, emulatorID: "brand-new"),
            .add
        )
    }

    @MainActor
    func testConsolesTabEditsThePicks() throws {
        let tab = ConsolesTabView()
        tab.load(picks: ["psx": BackendID.libretro, "wii": "gone"], emulators: emulators)
        let psx = try XCTUnwrap(tab.popUps.first)
        XCTAssertEqual(psx.itemTitles, ["Automatic", "DUCKSTATION", "LIBRETRO"])
        XCTAssertEqual(psx.titleOfSelectedItem, "LIBRETRO")
        XCTAssertEqual(tab.popUps.last?.itemTitles.first, "Off")

        psx.selectItem(at: 0)
        _ = psx.target?.perform(psx.action, with: psx)
        XCTAssertEqual(tab.draft, ["wii": "gone"])

        tab.setEmulators([emulators[1]])
        XCTAssertTrue(tab.popUps.isEmpty)
        // Look at the layout with MAMER_SNAPSHOT_DIR set.
        guard let folder = ProcessInfo.processInfo.environment["MAMER_SNAPSHOT_DIR"] else { return }
        tab.setEmulators(emulators)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 420), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = tab
        tab.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(tab.bitmapImageRepForCachingDisplay(in: tab.bounds))
        tab.cacheDisplay(in: tab.bounds, to: image)
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + "/consoles.png"))
    }
}
