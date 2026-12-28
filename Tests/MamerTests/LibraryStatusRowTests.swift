import XCTest
@testable import mamer

/// The scan bar shares the status row with the title and the game count.
@MainActor
final class LibraryStatusRowTests: XCTestCase {
    private final class NoMetadataEditing: GameMetadataEditing {
        func artworkSources(for game: GameDefinition) -> [AgentDescriptor] { [] }
        func fetchedInfo(for game: GameDefinition) -> GameMetadata { GameMetadata() }
        func artworkOptions(for game: GameDefinition) -> AsyncStream<ArtworkOption> { AsyncStream { $0.finish() } }
        func hasCustomArtwork(for game: GameDefinition) -> Bool { false }
        func setCustomArtwork(_ image: Data, for game: GameDefinition) throws {}
        func setCustomArtwork(from file: URL, for game: GameDefinition) throws {}
        func removeCustomArtwork(for game: GameDefinition) {}
        func refreshMetadata(for game: GameDefinition) {}
        func searchMatches(_ text: String, for game: GameDefinition) -> AsyncStream<MatchSearchBatch> {
            AsyncStream { $0.finish() }
        }
    }

    private struct NoRevealing: FileRevealing {
        func canReveal(_ url: URL) -> Bool { false }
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

    func testGetInfoCopiesAsThePlatformUntilToldOtherwise() {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/mamer-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let overrides = GameInfoOverridesStore(paths: paths, fs: fs)
        var platformCopies = true
        let editor = NoMetadataEditing()
        let panel = GameInfoPanelController(
            overrides: overrides, metadataEditor: editor, gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            fileRevealer: NoRevealing(), systemMappingsProvider: { MAMEMappingConfig() },
            copiesRemoteGames: { _ in platformCopies }, isRemote: { $0.path.hasPrefix("/share") },
            links: RecordingLinks()
        )
        defer { panel.window?.close() }
        let game = GameDefinition.fixture(shortName: "pong", title: "Pong", mediaPath: "/share/pong.zip")
        var own: Bool? { overrides.overrides(for: game.id).copiesToLocal }

        panel.present(game: game)
        XCTAssertEqual(panel.copyRow?.isHidden, false)
        XCTAssertEqual(panel.copyCheckbox.state, .on)
        panel.copyCheckbox.performClick(nil)
        XCTAssertEqual(own, false)
        panel.copyCheckbox.performClick(nil)
        XCTAssertNil(own, "follows the platform again")
        platformCopies = false
        panel.present(game: game)
        XCTAssertEqual(panel.copyCheckbox.state, .off)

        panel.present(game: .fixture(shortName: "tank", title: "Tank", mediaPath: "/local/tank.zip"))
        XCTAssertEqual(panel.copyRow?.isHidden, true)
    }

    func testEscapeDropsTheSelectionAndTheMenuSaysWhatItFetches() throws {
        let fs = FakeFS()
        let directory = URL(fileURLWithPath: "/mamer-tests", isDirectory: true)
        let paths = AppPaths(supportDirectory: directory, cacheDirectory: directory)
        let favorites = FavoriteStore(paths: paths, fs: fs)
        let controller = LibraryViewController(
            library: makeLibrary([.fixture(shortName: "pong", title: "Pong")], fs: fs, paths: paths, favorites: favorites),
            favorites: favorites,
            artworkLoader: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            metadataEditor: NoMetadataEditing(), gameMappings: MAMEGameMappingStore(paths: paths, fs: fs),
            systemMappings: MAMEMappingConfig(), fileRevealer: NoFileRevealer(), isRemoteGame: { _ in false },
            accessibility: FakeAccessibility(), links: RecordingLinks(), notifications: NotificationCenter()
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
        let directory = URL(fileURLWithPath: "/mamer-tests", isDirectory: true)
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
            accessibility: FakeAccessibility(), links: RecordingLinks(), notifications: NotificationCenter()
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
