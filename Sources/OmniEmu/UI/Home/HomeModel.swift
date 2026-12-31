import AppKit
import Observation
import SwiftUI

/// What Home asks of the library around it.
@MainActor
protocol HomeActions: AnyObject {
    func play(_ game: GameDefinition)
    func toggleFavorite(of game: GameDefinition)
    func showInfo(for game: GameDefinition)
    func canReveal(_ game: GameDefinition) -> Bool
    func reveal(_ game: GameDefinition)
    func remove(_ game: GameDefinition)
    /// False when files cannot be taken now.
    func importGames(_ files: [URL]) -> Bool
}

/// State of the Home view: its shelves, and the page of the game that was
/// clicked. The cover leaves its shelf, flies to the page and back again.
/// The grid shows pages the same way, without the shelves.
@MainActor
@Observable
final class HomeModel {
    struct Page: Identifiable, Equatable {
        /// Where the cover is.
        enum Stage {
            /// Still, or again, on the shelf.
            case arriving, leaving
            case shown
            /// Enlarged over the page.
            case zoomed
        }

        let id = UUID()
        let gameID: String
        /// The tile it was opened from: a game can be on two shelves.
        let tileID: String
        /// The tile's cover, in the coordinates of the view.
        let source: CGRect
        let cover: NSImage?
        var stage: Stage = .arriving
        /// The cover has landed. Until then clicks are not meant for the page:
        /// the second of a double click would launch the game.
        var hasLanded = false
        /// Pictures of the game being played, as they were found.
        var screens: [NSImage] = []
        /// The one enlarged over the page.
        var openScreen: Int?
    }

    private(set) var shelves: [HomeShelf] = []
    private(set) var page: Page? {
        didSet {
            if (oldValue == nil) != (page == nil) { onPagePresenceChange?() }
        }
    }
    private(set) var showsShelves = true
    /// A double-click launches a game instead of a click opening its page.
    var launchesDirectly = false
    /// Covers on pages are boxes that can be turned round.
    var showsBoxesIn3D = true
    /// Size of what is on the shelves, relative to the usual one.
    var tileScale: CGFloat = 1
    /// False while a game needs the memory more.
    private(set) var showsPictures = true
    /// Goes up when covers should be looked up again.
    private(set) var artworkRevision = 0
    /// Goes up when the open page should look its other pictures up again.
    private(set) var mediaRevision = 0
    private(set) var lastPlayed: [String: Date] = [:]

    @ObservationIgnored let artwork: ArtworkImageLoader
    @ObservationIgnored let pictures: GamePictureLibrary
    @ObservationIgnored let boxStills: BoxStills
    @ObservationIgnored private let boxScans: BoxScanFinding
    @ObservationIgnored let setupPrompts: ConsoleSetupPrompts
    /// Nil when nothing tells how games will run.
    @ObservationIgnored let outlook: GameOutlookReading?
    @ObservationIgnored weak var actions: HomeActions?
    /// Called when a page opens or starts to close.
    @ObservationIgnored var onPageChange: (() -> Void)?
    /// Called when a page comes on screen or has left it.
    @ObservationIgnored var onPagePresenceChange: (() -> Void)?
    @ObservationIgnored let history: PlayHistoryReading
    @ObservationIgnored private let info: (GameDefinition) -> GameMetadata
    @ObservationIgnored private let hasSavedPlace: (GameDefinition) -> Bool
    @ObservationIgnored private let accessibility: AccessibilityReading
    private var games: [String: GameDefinition] = [:]
    @ObservationIgnored private var order: [GameDefinition] = []
    @ObservationIgnored private var emptyConsoles: [ConsoleCatalog.Console] = []
    @ObservationIgnored private let heldPictures = NSHashTable<AnyObject>.weakObjects()

    init(
        artwork: ArtworkImageLoader,
        pictures: GamePictureLibrary,
        boxStills: BoxStills,
        boxScans: BoxScanFinding,
        setupPrompts: ConsoleSetupPrompts,
        history: PlayHistoryReading,
        info: @escaping (GameDefinition) -> GameMetadata,
        hasSavedPlace: @escaping (GameDefinition) -> Bool,
        accessibility: AccessibilityReading,
        outlook: GameOutlookReading? = nil
    ) {
        self.outlook = outlook
        self.artwork = artwork
        self.pictures = pictures
        self.boxStills = boxStills
        self.boxScans = boxScans
        self.setupPrompts = setupPrompts
        self.history = history
        self.info = info
        self.hasSavedPlace = hasSavedPlace
        self.accessibility = accessibility
    }

    /// The game whose page is open.
    var openGame: GameDefinition? {
        page.flatMap { $0.stage == .leaving ? nil : games[$0.gameID] }
    }

    func game(on page: Page) -> GameDefinition? { games[page.gameID] }

    func summary(of game: GameDefinition) -> String? { info(game).summary }

    func continuesSavedPlace(_ game: GameDefinition) -> Bool { hasSavedPlace(game) }

    /// What the game's cover is shown in, on its shelf and on its page.
    func packaging(for game: GameDefinition, cover: NSImage?) -> GamePackaging {
        packaging(for: game, coverSize: cover?.size)
    }

    func packaging(for game: GameDefinition, coverSize: CGSize?) -> GamePackaging {
        guard showsBoxesIn3D else { return .bare }
        return .of(consoleKey: game.consoleKey, coverAspect: GamePageLayout.aspect(of: coverSize))
    }

    /// Arcade games never came in a box.
    func showsBox(for game: GameDefinition) -> Bool { packaging(for: game, cover: nil) != .bare }

    /// - Parameter backLayout: of the packaging the game is shown in.
    func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans? {
        await boxScans.boxScans(for: game, backLayout: backLayout)
    }

    // MARK: - Content

    /// A page stays open while its game is still among them.
    /// - Parameter emptyConsoles: Get a shelf although they have no games.
    func show(_ games: [GameDefinition], emptyConsoles: [ConsoleCatalog.Console] = [], withShelves showsShelves: Bool = true) {
        self.showsShelves = showsShelves
        self.emptyConsoles = emptyConsoles
        if showsShelves { setupPrompts.reload() }
        order = games
        self.games = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        arrange()
        if let page, self.games[page.gameID] == nil { removePage() }
    }

    func historyChanged() { arrange() }

    func reloadArtwork() { artworkRevision += 1 }

    // MARK: - Making room for a game

    /// Has `picture` dropped with the others. A shelf keeps the state of
    /// tiles that scrolled away but no longer updates them, so the views
    /// cannot see to it themselves.
    func hold(_ picture: any DroppablePicture) { heldPictures.add(picture) }

    func dropPictures() {
        showsPictures = false
        heldPictures.allObjects.forEach { ($0 as? any DroppablePicture)?.drop() }
        page?.openScreen = nil
        page?.screens = []
    }

    func restorePictures() {
        showsPictures = true
        artworkRevision += 1
        mediaRevision += 1
    }

    /// The pictures in a game's slots changed.
    func mediaChanged(gameID: String) {
        guard let game = games[gameID] else { return }
        pictures.forget(game)
        guard page?.gameID == gameID else { return }
        page?.openScreen = nil
        page?.screens = []
        mediaRevision += 1
    }

    private func arrange() {
        lastPlayed = history.lastPlayed
        // Hidden shelves would load pictures for nobody.
        shelves = showsShelves ? HomeShelf.shelves(for: order, lastPlayed: lastPlayed, emptyConsoles: emptyConsoles) : []
    }

    // MARK: - Pages

    func open(_ game: GameDefinition, tileID: String, source: CGRect, cover: NSImage?) {
        guard openGame == nil else { return }
        page = Page(gameID: game.id, tileID: tileID, source: source, cover: cover)
        onPageChange?()
    }

    /// The page is on screen, with its cover still on the shelf.
    func pageAppeared() {
        guard let page, page.stage == .arriving else { return }
        move(to: .shown) { [weak self] in
            guard self?.page?.id == page.id else { return }
            self?.page?.hasLanded = true
        }
    }

    func toggleZoom() {
        switch page?.stage {
        case .shown: move(to: .zoomed)
        case .zoomed: move(to: .shown)
        case .arriving, .leaving, nil: break
        }
    }

    // MARK: - Screenshots

    private static let screenLimit = 12

    /// False when the page is closed or wants no more.
    func add(_ screen: NSImage, to pageID: UUID) -> Bool {
        guard showsPictures, let page, page.id == pageID, page.screens.count < Self.screenLimit else { return false }
        animate { self.page?.screens.append(screen) }
        return true
    }

    func openScreen(_ index: Int) {
        guard let page, page.stage == .shown, page.screens.indices.contains(index) else { return }
        animate { self.page?.openScreen = index }
    }

    func stepScreen(by step: Int) {
        guard let page, let index = page.openScreen, page.screens.indices.contains(index + step) else { return }
        animate { self.page?.openScreen = index + step }
    }

    func closeScreen() {
        guard page?.openScreen != nil else { return }
        animate { self.page?.openScreen = nil }
    }

    private func animate(_ change: () -> Void) {
        withAnimation(accessibility.reducesMotion ? nil : .easeOut(duration: 0.2), change)
    }

    // MARK: - Back

    /// One step back: from an enlarged picture or cover to the page, from the page to
    /// the shelves. False when already there.
    @discardableResult
    func goBack() -> Bool {
        guard let page, page.stage != .leaving else { return false }
        if page.openScreen != nil {
            closeScreen()
            return true
        }
        if page.stage == .zoomed {
            move(to: .shown)
            return true
        }
        move(to: .leaving) { [weak self] in
            // Another page may have opened meanwhile.
            guard self?.page?.id == page.id else { return }
            self?.page = nil
        }
        onPageChange?()
        return true
    }

    /// Back to the shelves without the flight.
    func removePage() {
        guard page != nil else { return }
        page = nil
        onPageChange?()
    }

    private func move(to stage: Page.Stage, then completion: @escaping () -> Void = {}) {
        guard !accessibility.reducesMotion else {
            page?.stage = stage
            completion()
            return
        }
        withAnimation(.spring(duration: 0.45, bounce: 0.12)) {
            page?.stage = stage
        } completion: {
            completion()
        }
    }
}
