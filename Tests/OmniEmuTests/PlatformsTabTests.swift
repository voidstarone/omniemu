import AppKit
import XCTest
@testable import OmniEmu

/// The Platforms tab's draft rules and its real controls.
@MainActor
final class PlatformsTabTests: XCTestCase {
    private let fs = FakeFS(strict: true)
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
        PlatformConfig(key: "psx", gameDirectories: ["/a", "/b"], usesDefaultFolder: false, artworkDirectories: ["/art"]),
        PlatformConfig(key: "gamecube"),
        PlatformConfig(key: "n64", gameDirectories: ["/n64"], usesDefaultFolder: false),
    ]

    private func draft(selecting key: String = "psx") -> PlatformsDraft {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        draft.load(platforms: platforms, emulators: emulators, picks: [:])
        draft.addPlatform(key)
        return draft
    }

    private final class Delegate: PlatformsTabViewDelegate {
        var edits = 0
        var folders: [String] = []
        /// What to answer to having removed the last folder, and the notices.
        var emptiedChoice = EmptiedFoldersChoice.leaveEmpty
        var emptied: [String] = []
        func platformsTabConfirmEmptied(platform: String, defaultFolder: String) -> EmptiedFoldersChoice {
            emptied.append("\(platform): \(defaultFolder)")
            return emptiedChoice
        }
        func platformsTabChanged() { edits += 1 }
        func platformsTabChooseExecutable(initialPath: String) -> String? { "/chosen" }
        func platformsTabChooseBIOS(message: String) -> [URL] { [URL(fileURLWithPath: "/bios.bin")] }
        func platformsTabChooseDirectories(message: String, startingAt path: String?) -> [URL] {
            folders.map { URL(fileURLWithPath: $0) }
        }
    }

    private func makeTab(selecting key: String = "psx") -> (PlatformsTabView, Delegate, NSWindow) {
        let tab = PlatformsTabView(application: ConfigSurroundings.fixture.application)
        let delegate = Delegate()
        tab.delegate = delegate
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tab
        tab.draft.addPlatform(key)
        var config = AppConfig(
            emulators: emulators, disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: nil, sindenBorder: nil,
            paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        config.platforms = platforms
        tab.load(config: config)
        tab.layoutSubtreeIfNeeded()
        return (tab, delegate, window)
    }

    // MARK: - Scan Games

    private final class Scanner: PlatformScanning {
        var isScanning = false
        var scans: [String] = []
        private var handlers: [() -> Void] = []

        func state(of consoleKey: String) -> PlatformScanState {
            isScanning ? .scanning : .ready(gameCount: 3)
        }
        func scan(consoleKey: String) {
            scans.append(consoleKey)
            isScanning = true
            handlers.forEach { $0() }
        }
        func observeScans(_ handler: @escaping () -> Void) { handlers.append(handler) }
    }

    func testScanButtonScansTheSelectedPlatformAndFollowsTheScan() {
        let (tab, _, window) = makeTab()
        defer { window.close() }
        XCTAssertTrue(tab.scanButton.isHidden, "nothing to scan with before setup finished")
        let scanner = Scanner()
        tab.scanner = scanner
        XCTAssertEqual(tab.scanStatus.stringValue, "3 games")

        tab.scanButton.performClick(nil)

        XCTAssertEqual(scanner.scans, ["psx"])
        XCTAssertFalse(tab.scanButton.isEnabled)
        XCTAssertEqual(tab.scanStatus.stringValue, "Scanning…")
    }

    func testCopyingIsChosenPerPlatform() {
        let (tab, delegate, window) = makeTab()
        defer { window.close() }
        XCTAssertEqual(tab.gamesView.copyCheckbox.state, .off)
        tab.gamesView.copyCheckbox.performClick(nil)
        XCTAssertEqual(delegate.edits, 1)
        XCTAssertEqual(tab.draft.platforms.filter(\.copiesRemoteGames).map(\.key), ["psx"])
    }

    func testCopyingIsLockedOnWhereTheCoreNeedsIt() {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        draft.load(platforms: platforms, emulators: emulators, picks: ["xbox": BackendID.libretro])
        draft.addPlatform("xbox")
        let view = PlatformGamesView(draft: draft) {}
        view.reload(enabled: true)
        XCTAssertEqual(view.copyCheckbox.state, .on)
        XCTAssertFalse(view.copyCheckbox.isEnabled)
        XCTAssertNotNil(view.copyCheckbox.toolTip)
        XCTAssertEqual(draft.selectedPlatform?.copiesRemoteGames, false, "the user's own choice stays")

        draft.addPlatform("psx")
        view.reload(enabled: true)
        XCTAssertEqual(view.copyCheckbox.state, .off)
        XCTAssertTrue(view.copyCheckbox.isEnabled)
        XCTAssertNil(view.copyCheckbox.toolTip)

        draft.copiesAllRemoteGames = true
        view.reloadCopying()
        XCTAssertEqual(view.copyCheckbox.state, .on)
        XCTAssertFalse(view.copyCheckbox.isEnabled)
        XCTAssertNotNil(view.copyCheckbox.toolTip)
    }

    /// Clicks the way the table gets it from its window.
    private func clickTick(row: Int, in tab: PlatformsTabView, _ window: NSWindow) throws {
        tab.table.scrollRowToVisible(row)
        let cell = tab.table.frameOfCell(atColumn: 0, row: row)
        let point = tab.table.convert(NSPoint(x: cell.minX + 10, y: cell.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        // Tracking the click takes the release from the queue.
        NSApplication.shared.postEvent(try event(.leftMouseUp), atStart: false)
        tab.table.mouseDown(with: try event(.leftMouseDown))
    }

    func testClickingATickHidesAPlatformAndShowsItAgain() throws {
        let (tab, delegate, window) = makeTab()
        defer { window.close() }
        let row = try XCTUnwrap(tab.draft.platforms.firstIndex { $0.key == "wii" })

        try clickTick(row: row, in: tab, window)
        XCTAssertEqual(tab.draft.platforms.filter { !$0.isShown }.map(\.key), ["wii"])
        XCTAssertEqual(delegate.edits, 1)

        try clickTick(row: row, in: tab, window)
        XCTAssertEqual(tab.draft.platforms.filter { !$0.isShown }.map(\.key), [])
        XCTAssertEqual(delegate.edits, 2)
    }

    func testTickingAConsoleThatIsNoPlatformYetAddsIt() throws {
        let (tab, delegate, window) = makeTab()
        defer { window.close() }
        XCTAssertEqual(tab.table.numberOfRows, ConsoleCatalog.all.count, "every console has a tick")
        let row = try XCTUnwrap(tab.draft.rows.firstIndex { $0.key == "snes" })
        XCTAssertFalse(tab.draft.isShown(row: row))
        XCTAssertEqual(tab.draft.value(row: row, column: "folders"), "")

        try clickTick(row: row, in: tab, window)

        XCTAssertEqual(tab.draft.platforms.filter(\.isShown).count, platforms.count + 1)
        XCTAssertEqual(tab.draft.selectedPlatform?.key, "snes")
        XCTAssertEqual(tab.table.selectedRow, tab.draft.selectedRow)
        XCTAssertEqual(tab.table.numberOfRows, ConsoleCatalog.all.count)
        XCTAssertEqual(delegate.edits, 1)
    }

    func testOnlyEmulatorsThatRunSomethingAreInUse() {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        let mame = emulator(BackendID.mame, "MAME")
        let arcade = [PlatformConfig(key: MAMELauncher.arcadeConsoleKey)]
        draft.load(platforms: arcade, emulators: emulators + [mame], picks: [:])
        XCTAssertEqual(
            draft.emulatorsInUse.map(\.id), [BackendID.retroArch, BackendID.libretro],
            "the built-in player runs arcade games; RetroArch has playlists"
        )

        draft.load(platforms: arcade, emulators: emulators + [mame], picks: [arcade[0].key: BackendID.mame])
        XCTAssertEqual(draft.emulatorsInUse.map(\.id), [BackendID.retroArch, BackendID.mame])
    }

    // MARK: - Playing inside OmniEmu

    private final class Cores: PlatformCoreInstalling {
        var state = PlatformCore.State.missing { didSet { handlers.forEach { $0() } } }
        var installs: [String] = []
        private var handlers: [@MainActor () -> Void] = []

        func core(for consoleKey: String) -> PlatformCore? {
            consoleKey == "wii" ? nil : PlatformCore(name: "Beetle", credit: LibretroCoreID.beetlePSX.credit, state: state)
        }
        func install(consoleKey: String) {
            installs.append(consoleKey)
            state = .downloading
        }
        func observeCores(_ handler: @escaping @MainActor () -> Void) { handlers.append(handler) }
    }

    private final class BIOS: PlatformBIOSInstalling {
        var isReady = false { didSet { handlers.forEach { $0() } } }
        var searches: [[String]] = []
        var added: [String] = []
        private var handlers: [@MainActor () -> Void] = []

        func bios(for consoleKey: String) -> PlatformBIOS? {
            guard consoleKey == "psx" else { return nil }
            return PlatformBIOS(
                files: [
                    .init(name: "scph5500.bin", region: "Japan", isInstalled: false),
                    .init(name: "scph5501.bin", region: "USA", isInstalled: isReady),
                ],
                acceptsAnyVersion: false, size: 512 * 1024, isReady: isReady, isSearching: false, note: nil,
                guide: "https://example.com/bios"
            )
        }
        func search(consoleKey: String, gameFolders: [String]) { searches.append(gameFolders) }
        func searchOnce(consoleKey: String, gameFolders: [String]) {
            if searches.isEmpty { search(consoleKey: consoleKey, gameFolders: gameFolders) }
        }
        func add(_ picked: [URL], consoleKey: String) { added += picked.map(\.path) }
        func observeBIOS(_ handler: @escaping @MainActor () -> Void) { handlers.append(handler) }
    }

    private func click(_ title: String, in tab: PlatformsTabView, line: UInt = #line) throws {
        let button = try XCTUnwrap(tab.emulatorView.playerGuide.buttons.first { $0.title == title }, title, line: line)
        XCTAssertTrue(button.isEnabled, title, line: line)
        button.performClick(nil)
    }

    func testGuidesFromCoreThroughBIOSToThePlayer() throws {
        let (tab, delegate, window) = makeTab()
        defer { window.close() }
        tab.draft.pickEmulator(BackendID.duckStation)
        tab.emulatorView.reload()
        let view = tab.emulatorView.playerGuide
        XCTAssertTrue(view.isHidden, "nothing to download with before setup finished")
        let cores = Cores()
        let bios = BIOS()
        tab.cores = cores
        tab.bios = bios
        XCTAssertEqual(view.guide?.steps.map(\.isDone), [false, false, false])
        let credit = try XCTUnwrap(view.guide?.steps[0].credit)
        XCTAssertTrue(String(credit.characters).contains("Thanks to Mednafen Team for making Beetle"))

        try click("Download Core", in: tab)
        cores.state = .failed("HTTP 503")
        XCTAssertTrue(try XCTUnwrap(view.guide).steps[0].text.contains("HTTP 503"))
        try click("Try Again", in: tab)
        XCTAssertEqual(cores.installs, ["psx", "psx"])
        XCTAssertEqual(bios.searches, [], "the BIOS comes after the core")

        cores.state = .installed
        XCTAssertEqual(bios.searches, [["/a", "/b"]], "looked for without asking")
        XCTAssertEqual(view.guide?.steps[0].credit, credit, "still thanked once the core is here")
        XCTAssertFalse(try XCTUnwrap(view.buttons.first { $0.title == "Use Built-in Player" }).isEnabled)
        try click("Search Again", in: tab)
        XCTAssertEqual(bios.searches.count, 2)
        try click("Choose BIOS…", in: tab)
        XCTAssertEqual(bios.added, ["/bios.bin"])

        bios.isReady = true
        XCTAssertEqual(view.guide?.steps.map(\.isDone), [true, true, false])
        XCTAssertTrue(try XCTUnwrap(view.guide).steps[1].text.contains("scph5500.bin (Japan)"), "still useful for Japanese games")
        XCTAssertEqual(tab.draft.picks, ["psx": BackendID.duckStation], "nothing so far changed the emulator")
        try click("Use Built-in Player", in: tab)
        XCTAssertEqual(tab.draft.picks, ["psx": BackendID.libretro])
        XCTAssertEqual(delegate.edits, 1)
        XCTAssertEqual(view.guide?.steps.map(\.isDone), [true, true, true])
    }

    func testSaysWhereToPutACoreThatOnlyTheUserCanBring() throws {
        let core = PlatformCore(
            name: "Cemu", credit: LibretroCoreID.cemu.credit, source: nil,
            state: .bringYourOwn(file: "cemu_libretro.dylib", folder: "/support/Player/Cores")
        )
        let step = PlatformPlayerGuide(platform: "Wii U", core: core, bios: nil, isInUse: false).steps[0]
        XCTAssertTrue(step.text.contains("does not include or offer"))
        XCTAssertTrue(step.text.contains("cemu_libretro.dylib"))
        XCTAssertTrue(step.text.hasSuffix("\n/support/Player/Cores"))
        XCTAssertEqual(step.buttons, [], "nothing to download")
    }

    func testTheAppHoldsNoCores() throws {
        var folders = [Bundle.main.bundleURL], names: [String] = []
        while let folder = folders.popLast() {
            for url in try RealDisk.files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: []) {
                var isFolder: ObjCBool = false
                _ = RealDisk.files.fileExists(atPath: url.path, isDirectory: &isFolder)
                // A framework's links lead to folders that are looked at anyway.
                let isLink = try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink ?? false
                if isFolder.boolValue, !isLink { folders.append(url) }
                names.append(url.lastPathComponent)
            }
        }
        XCTAssertTrue(names.contains("Info.plist"), "looked inside the app")
        XCTAssertEqual(names.filter { $0.contains("_libretro") }, [])
    }

    func testALaunchProblemLeadsToThePlatformsEmulator() {
        let (tab, _, window) = makeTab()
        defer { window.close() }
        tab.showEmulator(of: "wii")
        XCTAssertEqual(tab.draft.selectedKey, "wii")
        XCTAssertEqual(tab.table.selectedRow, 3)
        XCTAssertFalse(tab.emulatorView.isHiddenOrHasHiddenAncestor)
        XCTAssertNotNil(tab.emulatorView.window, "its tab is the one shown")
        tab.showEmulator(of: "nes")
        XCTAssertEqual(tab.draft.selectedKey, "wii", "nothing to show for a platform that is not listed")
    }

    func testPlatformsWithoutBIOSSkipThatStep() {
        let (tab, _, window) = makeTab(selecting: "n64")
        defer { window.close() }
        tab.cores = Cores()
        tab.bios = BIOS()
        XCTAssertEqual(tab.emulatorView.playerGuide.guide?.steps.count, 2)
    }

    func testOffersNoCoreForAPlatformTheBuiltInPlayerCannotRun() {
        let (tab, _, window) = makeTab(selecting: "wii")
        defer { window.close() }
        tab.cores = Cores()
        XCTAssertTrue(tab.emulatorView.playerGuide.isHidden)
    }

    func testBIOSInstallerExplainsAFileThatIsNoBIOS() async throws {
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: folder) }
        let installer = PlatformBIOSInstallerImpl(firmware: LibretroFirmwareStoreImpl(directory: folder.appendingPathComponent("System"), files: fs))
        XCTAssertNil(installer.bios(for: "n64"))
        let wrong = folder.appendingPathComponent("wrong.bin")
        try fs.writeData(Data(count: 4 << 20), to: wrong, options: [])

        for (file, ready, words) in [(wrong, false, "cannot use that BIOS"), (folder.appendingPathComponent("b.zip"), false, "Unpack")] {
            installer.add([file], consoleKey: "ps2")
            XCTAssertEqual(installer.bios(for: "ps2")?.isSearching, true)
            for _ in 0 ..< 500 where installer.bios(for: "ps2")?.isSearching == true { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(installer.bios(for: "ps2")?.isReady, ready)
            XCTAssertTrue(installer.bios(for: "ps2")?.note?.contains(words) ?? false, words)
        }
        try fs.writeData((Data("....ROMVER".utf8) + Data(count: (4 << 20) - 10)), to: wrong, options: [])
        installer.add([wrong], consoleKey: "ps2")
        for _ in 0 ..< 500 where installer.bios(for: "ps2")?.isSearching == true { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(installer.bios(for: "ps2")?.isReady, true)
        XCTAssertNil(installer.bios(for: "ps2")?.note)
    }

    // MARK: - Draft

    func testPlatformsListByTitleWithTheirEmulator() {
        let draft = draft()
        let rows = draft.platforms.indices.map { row in
            ["platform", "emulator", "folders"].map { draft.value(row: row, column: $0) ?? "" }
        }
        XCTAssertEqual(rows, [
            ["GameCube", "Built-in Player", "0"],
            ["Nintendo 64", "Built-in Player", "1"],
            ["PlayStation", "Built-in Player", "2"],
            ["Wii", "Built-in Player", "0"],
        ])
    }

    func testOffersEveryEmulatorAbleToRunThePlatform() {
        let draft = draft()
        XCTAssertEqual(draft.emulatorOptions.map(\.id), [BackendID.duckStation, BackendID.retroArch, BackendID.libretro])
        XCTAssertEqual(draft.automaticEmulator?.id, BackendID.libretro)
        draft.addPlatform("ps2")
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: draft.emulatorOptions.map { ($0.id, $0.isSetUp) }),
            [BackendID.pcsx2: false, BackendID.retroArch: true, BackendID.libretro: true]
        )
        XCTAssertEqual(draft.currentEmulator?.id, BackendID.libretro)

        draft.pickEmulator(BackendID.pcsx2)
        XCTAssertEqual(draft.currentEmulator?.displayName, "PCSX2")
        XCTAssertEqual(draft.currentEmulator?.executable, "", "the user still has to say where it is")
    }

    func testPickingAndRemovingAnEmulator() {
        let draft = draft()
        draft.pickEmulator(BackendID.duckStation)
        XCTAssertEqual(draft.picks, ["psx": BackendID.duckStation])
        XCTAssertEqual(draft.gameDirectories, ["/a", "/b"], "the folders stay with the platform")
        draft.removeCurrentEmulator()
        XCTAssertEqual(draft.picks, [:])
        XCTAssertEqual(draft.currentEmulator?.id, BackendID.libretro)
    }

    func testAddingPlatforms() {
        let draft = draft()
        XCTAssertFalse(draft.addableConsoles.contains { $0.key == "psx" })
        XCTAssertFalse(draft.addPlatform("  "))
        draft.addPlatform("megadriv")
        XCTAssertEqual(draft.selectedKey, "genesis", "software lists of known consoles are that console")
        draft.addPlatform("C64")
        XCTAssertEqual(draft.selectedPlatform, PlatformConfig(key: "c64"))
    }

    func testAPlatformWithItsCoreInvitesToDragInItsBIOS() throws {
        let (tab, _, window) = makeTab()
        defer { window.close() }
        let bios = BIOS()
        let cores = Cores()
        cores.state = .installed
        tab.cores = cores
        tab.bios = bios
        tab.showEmulator(of: "psx")
        XCTAssertEqual(tab.detailTabs.selectedTabViewItem?.identifier as? String, "emulator")
        XCTAssertEqual(bios.searches.count, 1, "the user may have it already")

        let well = try XCTUnwrap(tab.emulatorView.playerGuide.guide?.steps[1].well)
        XCTAssertTrue(well.text.contains("scph5500.bin (Japan), scph5501.bin (USA)"))
        XCTAssertEqual(well.link?.runs.first?.link, URL(string: "https://example.com/bios"))
        let view = try XCTUnwrap(tab.emulatorView.playerGuide.well)
        let files = ["/mine/a.bin", "/mine/b.bin"].map { URL(fileURLWithPath: $0, isDirectory: false) }
        XCTAssertTrue(view.dropView.canAccept(files))
        XCTAssertTrue(view.dropView.onDrop(files))
        XCTAssertEqual(bios.added, ["/mine/a.bin", "/mine/b.bin"])

        bios.isReady = true
        XCTAssertNil(tab.emulatorView.playerGuide.well, "nothing left to ask for")
    }

    func testEveryPlatformWithABIOSSaysWhichFilesAndWhereToReadAboutThem() throws {
        let folder = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let installer = PlatformBIOSInstallerImpl(firmware: LibretroFirmwareStoreImpl(directory: folder, files: fs))
        let core = PlatformCore(name: "Core", credit: LibretroCoreID.beetlePSX.credit, state: .missing)
        for (key, name) in [
            ("psx", "scph5501.bin"), ("saturn", "sega_101.bin"), ("ps2", "scph39001.bin"), ("ps3", "PS3UPDAT.PUP"),
            ("neogeo", "neogeo.zip"), ("segacd", "bios_CD_U.bin"), ("pcenginecd", "syscard3.pce"), ("xbox", "mcpx_1.0.bin"),
        ] {
            let bios = try XCTUnwrap(installer.bios(for: key))
            let step = PlatformPlayerGuide(platform: key, core: core, bios: bios, isInUse: true).steps[1]
            XCTAssertEqual(step.text.contains("copy it from a console you own"), key != "ps3", key)
            XCTAssertEqual(step.text.contains("copies online"), key != "ps3", key)
            XCTAssertEqual(step.text.contains("free download"), key == "ps3", key)
            let well = try XCTUnwrap(step.well)
            XCTAssertTrue(well.text.contains(name), key)
            XCTAssertEqual(well.link?.runs.first?.link?.scheme, "https", key)
        }
        XCTAssertTrue(LibretroSystem.all.allSatisfy { $0.firmware.isEmpty == ($0.firmwareGuide == nil) })
    }

    func testFolderEditingRules() {
        XCTAssertEqual(FolderListEditing.replacing(" ~/roms ", at: 0, in: ["/a", "/b"]), [("~/roms" as NSString).expandingTildeInPath, "/b"])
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

    private static let defaultFolder = "/fake/support/PlayStation/games"

    func testRemovingTheLastFolderTellsWhereGamesGo() {
        let (tab, delegate, _) = makeTab()
        let games = tab.gamesView.games
        for _ in 0 ..< 2 {
            games.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            games.removeButton.performClick(nil)
        }
        XCTAssertEqual(delegate.emptied, ["PlayStation: \(Self.defaultFolder)"], "only for the last one")
        XCTAssertEqual(tab.draft.gameDirectories, [], "the notice adds nothing")
        XCTAssertEqual(tab.draft.selectedPlatform?.usesDefaultFolder, false)
    }

    func testAnotherFolderCanBeChosenInsteadOfTheLast() {
        let (tab, delegate, _) = makeTab(selecting: "n64")
        delegate.emptiedChoice = .chooseFolder
        delegate.folders = ["/other"]
        tab.gamesView.games.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        tab.gamesView.games.removeButton.performClick(nil)
        XCTAssertEqual(tab.draft.gameDirectories, ["/other"])
    }

    func testTheDefaultFolderIsListedAndCanBeRemovedAndRestored() {
        let (tab, _, _) = makeTab()
        XCTAssertFalse(tab.gamesView.restoreButton.isHidden)
        tab.gamesView.restoreButton.performClick(nil)
        XCTAssertEqual(tab.draft.gameDirectories, ["/a", "/b", Self.defaultFolder])
        XCTAssertEqual(tab.draft.selectedPlatform?.gameDirectories, ["/a", "/b"], "not kept as a path")
        XCTAssertTrue(tab.gamesView.restoreButton.isHidden)

        tab.gamesView.games.table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        tab.gamesView.games.removeButton.performClick(nil)
        XCTAssertEqual(tab.draft.gameDirectories, ["/a", "/b"])
        XCTAssertEqual(tab.draft.selectedPlatform?.usesDefaultFolder, false)
    }

    func testTheBuiltInPlayerTakesNoArguments() {
        let (tab, _, _) = makeTab()
        XCTAssertTrue(tab.emulatorView.argumentRows.allSatisfy(\.isHidden), "the default runs in it")
        let popUp = tab.emulatorView.emulatorPopUp
        popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: BackendID.duckStation))
        _ = popUp.target?.perform(popUp.action, with: popUp)
        XCTAssertTrue(tab.emulatorView.argumentRows.allSatisfy { !$0.isHidden })
        popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: BackendID.libretro))
        _ = popUp.target?.perform(popUp.action, with: popUp)
        XCTAssertTrue(tab.emulatorView.argumentRows.allSatisfy(\.isHidden))
        XCTAssertTrue(tab.emulatorView.ownFolders.isHidden, "no folders for several platforms any more")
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
        XCTAssertEqual(popUp.titleOfSelectedItem, "Automatic (Built-in Player)")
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
        tab.draft.pickEmulator(BackendID.duckStation)
        tab.emulatorView.reload()
        XCTAssertFalse(tab.emulatorView.executableRow.isHidden)
        XCTAssertTrue(tab.emulatorView.bundledHint.isHidden)

        tab.draft.pickEmulator(BackendID.libretro)
        tab.emulatorView.reload()
        XCTAssertTrue(tab.emulatorView.executableRow.isHidden)
        XCTAssertFalse(tab.emulatorView.bundledHint.isHidden)
    }

    func testPickingTheBuiltInPlayerSetsItUpReadyToRun() {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        draft.load(platforms: platforms, emulators: [], picks: [:])
        draft.addPlatform("psx")
        draft.pickEmulator(BackendID.libretro)
        XCTAssertEqual(draft.currentEmulator?.executable, "/fake/OmniEmu.app/Contents/Helpers/OmniEmuPlayer.app/Contents/MacOS/OmniEmuPlayer")
        draft.pickEmulator(BackendID.duckStation)
        XCTAssertEqual(draft.currentEmulator?.executable, "", "an installed emulator is the user's to locate")
    }

    /// Look at the layout with OMNIEMU_SNAPSHOT_DIR set.
    func testLayout() throws {
        for (key, inner) in [("psx", "games"), ("psx", "emulator"), ("wii", "emulator"), ("n64", "emulator"), ("retro", "emulator"), ("builtin", "emulator")] {
            let (tab, _, window) = makeTab(selecting: ["retro", "builtin"].contains(key) ? "psx" : key)
            if ["retro", "builtin"].contains(key) {
                let popUp = tab.emulatorView.emulatorPopUp
                popUp.selectItem(at: popUp.indexOfItem(withRepresentedObject: key == "retro" ? BackendID.retroArch : BackendID.libretro))
                _ = popUp.target?.perform(popUp.action, with: popUp)
            }
            let cores = Cores()
            cores.state = .installed
            let bios = BIOS()
            bios.isReady = key == "builtin"
            tab.cores = cores
            tab.bios = bios
            tab.detailTabs.selectTabViewItem(withIdentifier: inner)
            tab.layoutSubtreeIfNeeded()
            XCTAssertFalse(tab.hasAmbiguousLayout)
            XCTAssertLessThanOrEqual(window.contentLayoutRect.height, 540, "content must not grow the window")
            guard let folder = ProcessInfo.processInfo.environment["OMNIEMU_SNAPSHOT_DIR"] else { continue }
            let image = try XCTUnwrap(tab.bitmapImageRepForCachingDisplay(in: tab.bounds))
            tab.cacheDisplay(in: tab.bounds, to: image)
            try image.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: "\(folder)/platforms-\(key)-\(inner).png"))
        }
    }
}
