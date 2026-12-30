import XCTest
@testable import OmniEmu

/// The scan bar shares the status row with the title and the game count.
@MainActor
final class LibraryStatusRowTests: XCTestCase {
    private struct NoRevealing: FileRevealing {
        func reveal(_ url: URL) {}
    }

    private func makeLibrary(_ games: [GameDefinition], fs: FakeFS, paths: AppPaths, favorites: FavoriteStore) -> GameLibrary {
        let repository = JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs)
        repository.replaceAll(with: games, scanRevision: GameLibrary.scanRevision)
        return GameLibrary(
            providers: [], favorites: favorites, infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
            repository: repository, fs: fs
        )
    }

    func testGetInfoCopiesAsThePlatformUntilToldOtherwise() async throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        var platformCopies = true
        let editor = NoMetadataEditing()
        let panel = GameInfoPanelController(
            overrides: overrides, metadataEditor: editor, gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            fileRevealer: NoRevealing(), systemMappingsProvider: { MAMEMappingConfig() },
            copiesRemoteGames: { _ in platformCopies }, needsLocalGames: { $0 == "xbox" },
            isRemote: { $0.path.hasPrefix("/share") },
            links: RecordingLinks(), files: fs
        )
        defer { panel.window?.close() }
        let game = GameDefinition.fixture(shortName: "pong", title: "Pong", mediaPath: "/share/pong.zip")
        var own: Bool? { overrides.overrides(for: game.id).copiesToLocal }

        panel.present(game: game)
        for _ in 0 ..< 200 where panel.copyRow?.isHidden != false { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(panel.copyRow?.isHidden, false, "once the drive has answered")
        XCTAssertEqual(panel.copyCheckbox.state, .on)
        panel.copyCheckbox.performClick(nil)
        XCTAssertEqual(own, false)
        panel.copyCheckbox.performClick(nil)
        XCTAssertNil(own, "follows the platform again")
        platformCopies = false
        panel.present(game: game)
        XCTAssertEqual(panel.copyCheckbox.state, .off)

        let halo = GameDefinition.fixture(shortName: "halo", title: "Halo", mediaPath: "/share/halo.iso", consoleKey: "xbox")
        var refused = GameInfoOverrides()
        refused.copiesToLocal = false
        overrides.set(refused, for: halo.id)
        panel.present(game: halo)
        XCTAssertEqual(panel.copyCheckbox.state, .on, "whatever was chosen before")
        XCTAssertFalse(panel.copyCheckbox.isEnabled)
        panel.present(game: game)
        XCTAssertTrue(panel.copyCheckbox.isEnabled)

        panel.present(game: .fixture(shortName: "tank", title: "Tank", mediaPath: "/local/tank.zip"))
        XCTAssertEqual(panel.copyRow?.isHidden, true)
    }

    func testGetInfoOffersTwoPlayersSideBySideForLinkedCabinetsOnly() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        let panel = GameInfoPanelController(
            overrides: overrides, metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            fileRevealer: NoRevealing(), systemMappingsProvider: { MAMEMappingConfig() },
            copiesRemoteGames: { _ in false }, isRemote: { _ in false }, links: RecordingLinks(), files: fs
        )
        defer { panel.window?.close() }
        let game = GameDefinition.linkedCabinetFixture
        try XCTSkipIf(LinkedCabinet.cabinet(for: game) == nil, "no core for this Mac")

        panel.present(game: game)
        XCTAssertEqual(panel.linkedRow?.isHidden, true, "there is no cabinet mode")
        XCTAssertEqual(panel.changesHint.stringValue, "Changes apply right away.")
        panel.offersCabinetMode = true
        XCTAssertTrue(panel.changesHint.stringValue.contains("cabinet mode"))
        XCTAssertEqual(panel.linkedRow?.isHidden, false)
        XCTAssertEqual(panel.linkedCheckbox.state, .on)
        panel.linkedCheckbox.performClick(nil)
        XCTAssertFalse(overrides.playsLinked(game))
        panel.linkedCheckbox.performClick(nil)
        XCTAssertNil(overrides.overrides(for: game.id).playsLinked)

        panel.present(game: .fixture(shortName: "pong", title: "Pong"))
        XCTAssertEqual(panel.linkedRow?.isHidden, true)
    }

    func testGetInfoFitsTheScreenAndScrolls() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        // From a MacBook Air at its usual setting to one with larger text.
        for visible in [NSRect(x: 0, y: 70, width: 1440, height: 793), NSRect(x: 0, y: 70, width: 1024, height: 533)] {
            let panel = GameInfoPanelController(
                overrides: GameInfoOverridesStore(paths: paths, fs: fs), metadataEditor: NoMetadataEditing(),
                gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
                fileRevealer: NoRevealing(), systemMappingsProvider: { MAMEMappingConfig() },
                isRemote: { _ in false }, links: RecordingLinks(), files: fs, visibleScreen: { _ in visible }
            )
            defer { panel.window?.close() }
            let window = try XCTUnwrap(panel.window)
            panel.present(game: .fixture(shortName: "pong", title: "Pong", emulatorID: BackendID.mame, consoleKey: "arcade"))
            window.layoutIfNeeded()
            XCTAssertLessThanOrEqual(window.frame.height, visible.height)
            XCTAssertLessThanOrEqual(window.frame.width, visible.width)
            let scroll = try XCTUnwrap(window.contentView?.subviews.first?.subviews.first as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertGreaterThanOrEqual(document.frame.height, 700, "no row is squeezed")
            XCTAssertEqual(document.frame.height > scroll.contentView.bounds.height, visible.height < 700, "the rest scrolls")
            XCTAssertEqual(scroll.contentView.bounds.minY, 0, "starts at the title")
        }
    }

    func testTheMediaSheetGivesWayOnASmallScreen() {
        XCTAssertEqual(GameMediaView.height(onScreenOf: 1037), 700)
        XCTAssertEqual(GameMediaView.height(onScreenOf: 600), 540)
        XCTAssertEqual(GameMediaView.height(onScreenOf: nil), 700)
    }

    func testGetInfoSetsTheWordsOnTheCabinet() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        let panel = GameInfoPanelController(
            overrides: overrides, metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            fileRevealer: NoRevealing(), systemMappingsProvider: { MAMEMappingConfig() },
            copiesRemoteGames: { _ in false }, isRemote: { _ in false }, links: RecordingLinks(), files: fs
        )
        defer { panel.window?.close() }
        let game = GameDefinition.fixture(
            shortName: "arcade/pong", title: "Pong", emulatorID: BackendID.libretro, launchName: "pong", consoleKey: "arcade"
        )
        func type(_ text: String) {
            panel.marqueeField.stringValue = text
            panel.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: panel.marqueeField))
        }

        panel.present(game: game)
        XCTAssertEqual(panel.marqueeRow?.isHidden, false)
        XCTAssertEqual(panel.marqueeField.placeholderString, "OMNIEMU")
        type(" Tom's Arcade ")
        XCTAssertEqual(overrides.overrides(for: game.id).marqueeText, "Tom's Arcade")
        XCTAssertEqual(GameInfoOverridesStore(paths: paths, fs: fs).overrides(for: game.id).marqueeText, "Tom's Arcade")
        panel.present(game: game)
        XCTAssertEqual(panel.marqueeField.stringValue, "Tom's Arcade")
        type("  ")
        XCTAssertNil(overrides.overrides(for: game.id).marqueeText)

        for other in [("smb", BackendID.libretro, "nes"), ("pong", BackendID.mame, "arcade")] {
            panel.present(game: .fixture(shortName: other.0, emulatorID: other.1, consoleKey: other.2))
            XCTAssertEqual(panel.marqueeRow?.isHidden, true, "no cabinet around it")
        }
    }

    func testEscapeDropsTheSelectionAndTheMenuSaysWhatItFetches() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let controller = LibraryViewController(
            library: makeLibrary([.fixture(shortName: "pong", title: "Pong")], fs: fs, paths: paths, favorites: favorites),
            favorites: favorites,
            artworkLoader: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            systemMappings: MAMEMappingConfig(), fileRevealer: NoFileRevealer(), isRemoteGame: { _ in false },
            home: .fixture(paths: paths, fs: fs), consoles: .fixture(paths: paths, fs: fs), viewModeMemory: FixedViewMode(.grid),
            accessibility: FakeAccessibility(), links: RecordingLinks(), files: fs, notifications: NotificationCenter()
        )
        defer { controller.tearDown() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        XCTAssertTrue(window.makeFirstResponder(controller.collectionView))
        controller.collectionView.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
        XCTAssertEqual(AppMainMenu.fetchMetadataTitle(selected: controller.selectedGame), "Fetch Metadata for “Pong”")

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53
        ))
        controller.collectionView.keyDown(with: escape)
        XCTAssertNil(controller.selectedGame)
        XCTAssertEqual(AppMainMenu.fetchMetadataTitle(selected: nil), "Fetch Missing Metadata for All Games")
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    func testTheScanBarSitsBetweenTheTitleAndTheCount() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/omniemu-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let library = GameLibrary(
            providers: [],
            favorites: favorites,
            infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
            repository: JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs),
            fs: fs
        )
        let progress = LibraryScanProgressImpl()
        let controller = LibraryViewController(
            library: library, favorites: favorites,
            artworkLoader: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            systemMappings: MAMEMappingConfig(), fileRevealer: NoFileRevealer(), isRemoteGame: { _ in false }, scanProgress: progress,
            home: .fixture(paths: paths, fs: fs), consoles: .fixture(paths: paths, fs: fs), viewModeMemory: FixedViewMode(.grid),
            accessibility: FakeAccessibility(), links: RecordingLinks(), files: fs, notifications: NotificationCenter()
        )
        defer { controller.tearDown() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 620), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.collectionView.enclosingScrollView)
        let gridFrame = grid.frame

        progress.setScanningFiles(true)
        window.layoutIfNeeded()

        let root = controller.view
        let bar = try XCTUnwrap(views(LibraryScanProgressBar.self, in: root).first)
        let row = try XCTUnwrap(bar.superview)
        let labels = row.subviews.compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(labels.first { $0.stringValue == "Select a game" })
        let count = try XCTUnwrap(labels.first { $0.stringValue == "0 games" })
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.frame.midY, title.frame.midY, accuracy: 1)
        XCTAssertEqual(bar.frame.midY, count.frame.midY, accuracy: 1)
        XCTAssertGreaterThan(bar.frame.width, 150)
        XCTAssertLessThanOrEqual(title.frame.maxX, bar.frame.minX)
        XCTAssertLessThanOrEqual(bar.frame.maxX, count.frame.minX)
        XCTAssertEqual(grid.frame, gridFrame, "the grid does not move for it")

        title.stringValue = String(repeating: "Long title ", count: 40)
        window.layoutIfNeeded()
        XCTAssertEqual(window.frame.width, 900, "a long title is cut, the window stays")
        XCTAssertLessThanOrEqual(count.frame.maxX, row.bounds.maxX + 2, "text frames reach 2 points past their alignment")
        XCTAssertGreaterThan(bar.frame.width, 150)
    }
}
