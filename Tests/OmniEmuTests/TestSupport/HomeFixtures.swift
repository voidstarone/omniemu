import Clocks
import AppKit
@testable import OmniEmu

final class FixedViewMode: LibraryViewModeMemory {
    var mode: LibraryViewMode
    var showsFilters = true
    var tileScale = 1.0
    init(_ mode: LibraryViewMode) { self.mode = mode }
}

/// Offers the same pictures for every game, and counts how often it is asked.
@MainActor
final class FakePictureFinder: GamePictureFinding {
    var options: [ArtworkOption]
    var choice = BackdropChoice.automatic
    private(set) var requests = 0

    init(_ options: [ArtworkOption] = []) { self.options = options }

    func backdropChoice(for game: GameDefinition) async -> BackdropChoice { choice }

    func screens(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        requests += 1
        return AsyncStream { continuation in
            options.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

@MainActor
final class NoBoxScans: BoxScanFinding {
    func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans? { nil }
}

final class StillAccessibility: AccessibilityReading {
    let reducesMotion = true
    let isVoiceOverRunning = false
}

@MainActor
extension HomeModel {
    /// Without motion, so every step is over at once.
    static func fixture(
        paths: AppPaths = .fixture, fs: FakeFS = FakeFS(), history: PlayHistoryReading? = nil,
        finder: GamePictureFinding = FakePictureFinder(), boxStills: BoxStills? = nil, boxScans: BoxScanFinding = NoBoxScans(),
        setup: ConsolePlayerSetup = FakeConsoleSetup()
    ) -> HomeModel {
        HomeModel(
            artwork: ArtworkImageLoader(resolver: ArtworkResolver(artworkDirectories: [:], paths: paths, fs: fs)),
            pictures: GamePictureLibrary(finder: finder, paths: paths, fs: fs),
            boxStills: boxStills ?? BoxStillsImpl(),
            boxScans: boxScans,
            setupPrompts: ConsoleSetupPrompts(setup: setup, icons: NoConsoleIcons()),
            history: history ?? PlayHistoryStore(paths: paths, fs: fs, clock: StubDateClock { Date(timeIntervalSince1970: 0) }),
            info: { _ in GameMetadata() },
            hasSavedPlace: { _ in false },
            accessibility: StillAccessibility()
        )
    }
}

@MainActor
extension HomeViewController {
    static func fixture(paths: AppPaths = .fixture, fs: FakeFS = FakeFS()) -> HomeViewController {
        let history = PlayHistoryStore(paths: paths, fs: fs, clock: StubDateClock { Date(timeIntervalSince1970: 0) })
        return HomeViewController(model: .fixture(paths: paths, fs: fs, history: history), history: history)
    }
}

@MainActor
final class NoMetadataEditing: GameMetadataEditing, GameMediaEditing {
    func chosenMedia(for game: GameDefinition) async -> ChosenMedia { ChosenMedia() }
    func automaticBox(for game: GameDefinition) async -> [MediaSlot: Data] { [:] }
    func availableMedia(for game: GameDefinition) -> AsyncStream<ArtworkOption> { AsyncStream { $0.finish() } }
    func setMedia(_ pictures: [Data], in slot: MediaSlot, for game: GameDefinition) async throws {}
    func suggestedSplit(of picture: Data, in slot: MediaSlot, for game: GameDefinition) async -> CGFloat? { nil }
    func split(_ picture: Data, at line: CGFloat, in slot: MediaSlot, for game: GameDefinition) async throws {}
    func leaveEmpty(_ slot: MediaSlot, for game: GameDefinition) async throws {}
    func useAutomatic(_ slot: MediaSlot, for game: GameDefinition) async throws {}

    func artworkSources(for game: GameDefinition) -> [AgentDescriptor] { [] }
    func fetchedInfo(for game: GameDefinition) -> GameMetadata { GameMetadata() }
    func refreshMetadata(for game: GameDefinition) {}
    func searchMatches(_ text: String, for game: GameDefinition) -> AsyncStream<MatchSearchBatch> {
        AsyncStream { $0.finish() }
    }
}
