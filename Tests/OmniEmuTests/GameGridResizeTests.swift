import XCTest
@testable import OmniEmu

/// The real grid, laid out at one width after another.
@MainActor
final class GameGridResizeTests: XCTestCase {
    private final class Grid: GameGridViewController {
        let scrollView = NSScrollView()

        override func loadView() {
            view = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700))
            installCollectionView(
                in: scrollView,
                tileStyle: .desktop,
                sectionInset: NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20),
                interitemSpacing: 18,
                lineSpacing: 22,
                background: .black
            )
            view.addSubview(scrollView)
            NSLayoutConstraint.activate([
                scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scrollView.topAnchor.constraint(equalTo: view.topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
    }

    private func makeGrid() -> Grid {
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
        let resolver = ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)
        return Grid(
            library: library, favorites: favorites, artworkLoader: ArtworkImageLoader(resolver: resolver),
            accessibility: FakeAccessibility(), notifications: .default
        )
    }

    func testRowsFillTheGridAndVisibleTilesFollowAsItResizes() throws {
        let grid = makeGrid()
        let window = NSWindow(contentRect: grid.view.frame, styleMask: [.resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = grid.view
        grid.setVisibleGames((0..<30).map { .fixture(shortName: "game\($0)") }, restoringSelectionOf: nil)

        for width in [1000, 1050, 1095, 1130, 900, 1400] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: 700))
            window.layoutIfNeeded()
            grid.collectionView.layoutSubtreeIfNeeded()

            let frames = (0..<30).compactMap {
                grid.collectionView.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))?.frame
            }
            let row = frames.filter { $0.minY == frames[0].minY }
            let room = grid.scrollView.contentView.bounds.width - 20
            XCTAssertEqual(row[0].minX, 20, accuracy: 1)
            XCTAssertEqual(try XCTUnwrap(row.last).maxX, room, accuracy: CGFloat(row.count), "row fills \(width)")
            XCTAssertTrue((175...230).contains(row[0].width), "\(row[0].width) at \(width)")

            let tile = try XCTUnwrap(grid.collectionView.item(at: IndexPath(item: 0, section: 0)))
            tile.view.layoutSubtreeIfNeeded()
            let poster = try XCTUnwrap(tile.view.subviews.first { $0 is GamePosterView })
            XCTAssertEqual(poster.frame.width, row[0].width, accuracy: 1)
            XCTAssertEqual(poster.frame.height, row[0].width, accuracy: 1, "the artwork box stays square")
        }
    }
}
