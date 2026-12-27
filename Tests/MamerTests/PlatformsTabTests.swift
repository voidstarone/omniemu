import AppKit
import XCTest
@testable import mamer

/// The Platforms tab's draft rules and its real controls.
@MainActor
final class PlatformsTabTests: XCTestCase {
    private func emulator(_ id: String, _ name: String) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: name, executable: "/apps/\(id)", extraArgs: ["-fullscreen"])
    }

    private var emulators: [EmulatorConfig] {
        var retroArch = emulator(BackendID.retroArch, "RetroArch")
        retroArch.mediaDirectories = [MediaDirectoryConfig(path: "/playlists")]
        return [
            emulator(BackendID.duckStation, "DuckStation"),
            emulator(BackendID.dolphin, "Dolphin"),
            retroArch,
            emulator(BackendID.libretro, "Built-in Player"),
        ]
    }

    private let platforms = [
        PlatformConfig(key: "wii"),
        PlatformConfig(key: "psx", gameDirectories: ["/a", "/b"], artworkDirectories: ["/art"]),
        PlatformConfig(key: "gamecube"),
        PlatformConfig(key: "n64", gameDirectories: ["/n64"]),
    ]

    private func draft(selecting key: String = "psx") -> PlatformsDraft {
        let draft = PlatformsDraft()
        draft.load(platforms: platforms, emulators: emulators, picks: [:])
        draft.addPlatform(key)
        return draft
    }

    private final class Delegate: PlatformsTabViewDelegate {
        var edits = 0
        var folders: [String] = []
        func platformsTabMarkDirty() { edits += 1 }
        func platformsTabChooseExecutable(initialPath: String) -> String? { "/chosen" }
        func platformsTabChooseDirectories(message: String, startingAt path: String?) -> [URL] {
            folders.map { URL(fileURLWithPath: $0) }
        }
    }

    private func makeTab(selecting key: String = "psx") -> (PlatformsTabView, Delegate, NSWindow) {
        let tab = PlatformsTabView()
        let delegate = Delegate()
        tab.delegate = delegate
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tab
        tab.draft.addPlatform(key)
        var config = AppConfig(
            emulators: emulators, disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: nil, sindenBorder: nil
        )
        config.platforms = platforms
        tab.load(config: config)
        tab.layoutSubtreeIfNeeded()
        return (tab, delegate, window)
    }

    // MARK: - Draft

    func testPlatformsListByTitleWithTheirEmulator() {
        let draft = draft()
        let rows = draft.platforms.indices.map { row in
            ["platform", "emulator", "folders"].map { draft.value(row: row, column: $0) ?? "" }
        }
        XCTAssertEqual(rows, [
            ["GameCube", "Dolphin", "0"],
            ["Nintendo 64", "None", "1"],
            ["PlayStation", "DuckStation", "2"],
            ["Wii", "Dolphin", "0"],
        ])
    }

    func testOffersEveryEmulatorAbleToRunThePlatform() {
        let draft = draft()
        XCTAssertEqual(draft.emulatorOptions.map(\.id), [BackendID.duckStation, BackendID.retroArch, BackendID.libretro])
        XCTAssertEqual(draft.automaticEmulator?.id, BackendID.duckStation)
        draft.addPlatform("ps2")
        XCTAssertEqual(draft.emulatorOptions.map(\.isSetUp), [true, false])
        XCTAssertNil(draft.currentEmulator)

        draft.pickEmulator(BackendID.pcsx2)
        XCTAssertEqual(draft.currentEmulator?.displayName, "PCSX2")
        XCTAssertEqual(draft.currentEmulator?.executable, "", "the user still has to say where it is")
    }

    func testPickingAndRemovingAnEmulator() {
        let draft = draft()
        draft.pickEmulator(BackendID.libretro)
        XCTAssertEqual(draft.picks, ["psx": BackendID.libretro])
        XCTAssertEqual(draft.gameDirectories, ["/a", "/b"], "the folders stay with the platform")
        draft.removeCurrentEmulator()
        XCTAssertEqual(draft.picks, [:])
        XCTAssertEqual(draft.currentEmulator?.id, BackendID.duckStation)
    }

    func testAddingAndRemovingPlatforms() {
        let draft = draft()
        XCTAssertFalse(draft.addableConsoles.contains { $0.key == "psx" })
        XCTAssertFalse(draft.addPlatform("  "))
        draft.addPlatform("megadriv")
        XCTAssertEqual(draft.selectedKey, "genesis", "software lists of known consoles are that console")
        draft.pickEmulator(BackendID.libretro)
        draft.removeSelectedPlatform()
        XCTAssertNil(draft.picks["genesis"])
        XCTAssertNotNil(draft.selectedPlatform)
        draft.addPlatform("C64")
        XCTAssertEqual(draft.selectedPlatform, PlatformConfig(key: "c64"))
    }

    func testFolderEditingRules() {
        XCTAssertEqual(FolderListEditing.replacing(" ~/roms ", at: 0, in: ["/a", "/b"]), [NSHomeDirectory() + "/roms", "/b"])
        XCTAssertNil(FolderListEditing.replacing("/b", at: 1, in: ["/a", "/b"]), "unchanged")
        XCTAssertNil(FolderListEditing.replacing("  ", at: 1, in: ["/a", "/b"]), "blank keeps the old path")
        XCTAssertNil(FolderListEditing.replacing("/x", at: 2, in: ["/a", "/b"]))
        XCTAssertEqual(FolderListEditing.adding(["/b", "/c"], to: ["/a", "/b"]), ["/a", "/b", "/c"])
    }

    // MARK: - Controls

    func testGamesTabEditsFolders() throws {
        let (tab, delegate, _) = makeTab()
        let games = tab.gamesView.games
        delegate.folders = ["/c"]
        games.addButton.performClick(nil)
        XCTAssertEqual(tab.draft.gameDirectories, ["/a", "/b", "/c"])
        XCTAssertEqual(tab.draft.value(row: 2, column: "folders"), "3")

        // A typed path is stored, also when Remove is pressed meanwhile.
        games.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        games.table.editColumn(0, row: 0, with: nil, select: true)
        try XCTUnwrap(games.table.currentEditor()).string = "/edited"
        games.table.commitCellEdit()
        XCTAssertEqual(tab.draft.gameDirectories.first, "/edited")
        games.table.editColumn(0, row: 0, with: nil, select: true)
        try XCTUnwrap(games.table.currentEditor()).string = "/again"
        games.removeButton.performClick(nil)
        XCTAssertEqual(tab.draft.gameDirectories, ["/b", "/c"])
        XCTAssertEqual(delegate.edits, 4)
    }

    func testAnUnfinishedEditStaysWithItsPlatform() throws {
        let (tab, _, _) = makeTab()
        let games = tab.gamesView.games.table
        games.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        games.editColumn(0, row: 0, with: nil, select: true)
        try XCTUnwrap(games.currentEditor()).string = "/edited"
        XCTAssertTrue(tab.selectionShouldChange(in: tab.table))
        tab.table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(tab.draft.selectedKey, "n64")
        XCTAssertEqual(tab.draft.gameDirectories, ["/n64"])
        XCTAssertEqual(tab.draft.platforms[2].gameDirectories, ["/edited", "/b"])
    }

    func testEmulatorTabPicksAnEmulator() throws {
        let (tab, delegate, _) = makeTab()
        let popUp = tab.emulatorView.emulatorPopUp
        XCTAssertEqual(popUp.titleOfSelectedItem, "Automatic (DuckStation)")
        XCTAssertEqual(tab.emulatorView.field(.executable).stringValue, "/apps/duckstation")
        XCTAssertTrue(tab.emulatorView.ownFolders.isHidden)

        popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: BackendID.retroArch))
        _ = popUp.target?.perform(popUp.action, with: popUp)
        XCTAssertEqual(tab.draft.picks, ["psx": BackendID.retroArch])
        XCTAssertEqual(tab.emulatorView.field(.executable).stringValue, "/apps/retroarch")
        XCTAssertFalse(tab.emulatorView.ownFolders.isHidden)
        XCTAssertEqual(tab.draft.ownDirectories, ["/playlists"])
        XCTAssertEqual(delegate.edits, 1)
    }

    func testTheBuiltInPlayerHasNoExecutableToChoose() {
        let (tab, _, _) = makeTab()
        XCTAssertFalse(tab.emulatorView.executableRow.isHidden)
        XCTAssertTrue(tab.emulatorView.bundledHint.isHidden)

        tab.draft.pickEmulator(BackendID.libretro)
        tab.emulatorView.reload()
        XCTAssertTrue(tab.emulatorView.executableRow.isHidden)
        XCTAssertFalse(tab.emulatorView.bundledHint.isHidden)
    }

    func testPickingTheBuiltInPlayerSetsItUpReadyToRun() {
        let draft = PlatformsDraft()
        draft.load(platforms: platforms, emulators: [], picks: [:])
        draft.addPlatform("psx")
        draft.pickEmulator(BackendID.libretro)
        XCTAssertEqual(draft.currentEmulator?.executable, EmulatorDetector.builtInPlayer.path)
        draft.pickEmulator(BackendID.duckStation)
        XCTAssertEqual(draft.currentEmulator?.executable, "", "an installed emulator is the user's to locate")
    }

    /// Look at the layout with MAMER_SNAPSHOT_DIR set.
    func testLayout() throws {
        for (key, inner) in [("psx", "Games"), ("psx", "Emulator"), ("wii", "Emulator"), ("n64", "Emulator"), ("retro", "Emulator"), ("builtin", "Emulator")] {
            let (tab, _, window) = makeTab(selecting: ["retro", "builtin"].contains(key) ? "psx" : key)
            if ["retro", "builtin"].contains(key) {
                let popUp = tab.emulatorView.emulatorPopUp
                popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: key == "retro" ? BackendID.retroArch : BackendID.libretro))
                _ = popUp.target?.perform(popUp.action, with: popUp)
            }
            tab.detailTabs.selectTabViewItem(withIdentifier: inner)
            tab.layoutSubtreeIfNeeded()
            XCTAssertFalse(tab.hasAmbiguousLayout)
            XCTAssertLessThanOrEqual(window.contentLayoutRect.height, 540, "content must not grow the window")
            guard let folder = ProcessInfo.processInfo.environment["MAMER_SNAPSHOT_DIR"] else { continue }
            let image = try XCTUnwrap(tab.bitmapImageRepForCachingDisplay(in: tab.bounds))
            tab.cacheDisplay(in: tab.bounds, to: image)
            try image.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: "\(folder)/platforms-\(key)-\(inner).png"))
        }
    }
}
