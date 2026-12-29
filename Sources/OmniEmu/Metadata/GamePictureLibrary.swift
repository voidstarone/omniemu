import AppKit

/// What the user wants behind a game's title.
enum BackdropChoice: Equatable, Sendable {
    case picture(Data)
    case nothing
    /// Whatever there is.
    case automatic
}

/// Finds pictures of a game being played, as opposed to its packaging.
@MainActor
protocol GamePictureFinding: AnyObject {
    /// Screenshots, backgrounds and title screens, as they are found.
    func screens(for game: GameDefinition) -> AsyncStream<ArtworkOption>
    func backdropChoice(for game: GameDefinition) async -> BackdropChoice
}

/// The pictures Home shows behind and below a game. The one behind it is
/// kept on disk, so it is there at once the next time.
@MainActor
final class GamePictureLibrary {
    private let finder: GamePictureFinding
    private let backdrops: ArtworkFileStore
    private let fs: FileSystem
    private let cache = NSCache<NSString, NSImage>()
    /// Games no source had a picture for; not asked about again until the
    /// next launch, or until their page is opened.
    private var withoutBackdrop: Set<String> = []

    init(finder: GamePictureFinding, paths: AppPaths, fs: FileSystem) {
        self.finder = finder
        self.fs = fs
        backdrops = ArtworkFileStore(directory: paths.backdropDirectory, fs: fs)
    }

    /// A picture to fill a wide area with; a title screen only when there is
    /// nothing better.
    func backdrop(for game: GameDefinition) async -> NSImage? {
        switch await finder.backdropChoice(for: game) {
        case .picture(let data): return NSImage(data: data)
        case .nothing: return nil
        case .automatic: break
        }
        if let kept = keptBackdrop(for: game) { return kept }
        guard !withoutBackdrop.contains(game.id) else { return nil }
        var titleScreen: ArtworkOption?
        for await option in finder.screens(for: game) {
            if [.background, .snap].contains(option.kind) { return keep(option, for: game) }
            if option.kind == .title { titleScreen = titleScreen ?? option }
        }
        guard !Task.isCancelled else { return nil }
        if let titleScreen { return keep(titleScreen, for: game) }
        withoutBackdrop.insert(game.id)
        return nil
    }

    /// The game's pictures changed: the one kept may be none of them now.
    func forget(_ game: GameDefinition) {
        cache.removeObject(forKey: game.id as NSString)
        withoutBackdrop.remove(game.id)
        backdrops.remove(emulatorID: game.emulatorID, shortName: game.shortName)
    }

    /// Every screen of the game, as they are found.
    func screens(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        finder.screens(for: game)
    }

    private func keptBackdrop(for game: GameDefinition) -> NSImage? {
        if let cached = cache.object(forKey: game.id as NSString) { return cached }
        guard let file = backdrops.existing(emulatorID: game.emulatorID, shortName: game.shortName).first,
              let data = try? fs.readData(from: file), let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: game.id as NSString)
        return image
    }

    private func keep(_ option: ArtworkOption, for game: GameDefinition) -> NSImage? {
        guard let image = NSImage(data: option.data) else { return nil }
        cache.setObject(image, forKey: game.id as NSString)
        do {
            try backdrops.write(option.data, emulatorID: game.emulatorID, shortName: game.shortName)
        } catch {
            NSLog("Home: cannot keep a picture of %@: %@", game.title, error.localizedDescription)
        }
        return image
    }
}

extension GamePictureLibrary: MemoryCache {
    func emptyMemory() { cache.removeAllObjects() }
}
