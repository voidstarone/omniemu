import Foundation

/// The image names libretro-thumbnails has for one system, with the
/// folders each name appears in ("Named_Boxarts").
struct LibretroThumbnailName: Codable, Equatable, Sendable {
    let name: String
    let folders: [String]
}

/// Lists a libretro-thumbnails repository through the GitHub tree API,
/// one request per image folder, and keeps the listing on disk for a week:
/// the unauthenticated API allows 60 requests an hour.
actor LibretroThumbnailIndex {
    private struct CacheFile: Codable {
        let fetched: Date
        let names: [LibretroThumbnailName]
    }

    private struct Tree: Decodable {
        struct Item: Decodable {
            let path: String
            let type: String
            let sha: String
        }

        let tree: [Item]
    }

    enum Failure: Error, Equatable {
        case unreachable(String)
    }

    private static let apiBase = "https://api.github.com/repos/libretro-thumbnails"
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private let http: HTTPClient
    private let cacheDirectory: URL
    private let fs: FileSystem
    private let now: @Sendable () -> Date
    private var loaded: [String: [LibretroThumbnailName]] = [:]

    init(http: HTTPClient, cacheDirectory: URL, fs: FileSystem, now: @escaping @Sendable () -> Date = Date.init) {
        self.http = http
        self.cacheDirectory = cacheDirectory
        self.fs = fs
        self.now = now
    }

    /// Every image name for a libretro system directory
    /// ("Sony - PlayStation 2"): from memory, the disk cache while it is
    /// fresh, else GitHub. A stale cache still answers when GitHub does not.
    func names(system: String) async -> Result<[LibretroThumbnailName], Failure> {
        if let names = loaded[system] { return .success(names) }
        let cached = readCache(system: system)
        if let cached, now().timeIntervalSince(cached.fetched) < Self.maxAge {
            loaded[system] = cached.names
            return .success(cached.names)
        }
        switch await fetch(system: system) {
        case .success(let names):
            loaded[system] = names
            writeCache(CacheFile(fetched: now(), names: names), system: system)
            return .success(names)
        case .failure(let failure):
            guard let cached else { return .failure(failure) }
            return .success(cached.names)
        }
    }

    private func fetch(system: String) async -> Result<[LibretroThumbnailName], Failure> {
        let repository = LibretroThumbnailsAgent.repositoryName(system: system)
        let root: Tree
        switch await tree(repository: repository, reference: "master") {
        case .success(let tree): root = tree
        case .failure(let failure): return .failure(failure)
        }
        var foldersByName: [String: [String]] = [:]
        // Box art first: it identifies a release best, so it leads each
        // entry's details and is the page its link opens.
        let folders = LibretroThumbnailsAgent.folders.filter { $0.1 == .boxart }
            + LibretroThumbnailsAgent.folders.filter { $0.1 != .boxart }
        for (folder, _) in folders {
            guard let item = root.tree.first(where: { $0.path == folder && $0.type == "tree" }) else { continue }
            guard case .success(let listing) = await tree(repository: repository, reference: item.sha) else { continue }
            for file in listing.tree where file.type == "blob" && file.path.hasSuffix(".png") {
                foldersByName[String(file.path.dropLast(4)), default: []].append(folder)
            }
        }
        return .success(foldersByName.map { LibretroThumbnailName(name: $0.key, folders: $0.value) }.sorted { $0.name < $1.name })
    }

    private func tree(repository: String, reference: String) async -> Result<Tree, Failure> {
        guard let url = URL(string: "\(Self.apiBase)/\(repository)/git/trees/\(reference)") else {
            return .failure(.unreachable(String(localized: "Bad repository name \(repository)")))
        }
        switch await http.get(url) {
        case .ok(let data):
            guard let tree = try? JSONDecoder().decode(Tree.self, from: data) else {
                return .failure(.unreachable(String(localized: "GitHub sent an unreadable listing.")))
            }
            return .success(tree)
        case .status(403), .status(429):
            return .failure(.unreachable(String(localized: "GitHub's hourly limit is reached. Try again later.")))
        case .status(404):
            return .failure(.unreachable(String(localized: "libretro has no thumbnails for \(repository).")))
        case .status(let code):
            return .failure(.unreachable(String(localized: "GitHub answered HTTP \(code).")))
        case .failed(let message):
            return .failure(.unreachable(message))
        }
    }

    private func cacheURL(system: String) -> URL {
        // Versioned: the entries' shape changed once (labels -> folders).
        cacheDirectory.appendingPathComponent("\(LibretroThumbnailsAgent.repositoryName(system: system)).v2.json")
    }

    private func readCache(system: String) -> CacheFile? {
        guard let data = try? fs.readData(from: cacheURL(system: system)) else { return nil }
        return try? JSONDecoder().decode(CacheFile.self, from: data)
    }

    private func writeCache(_ cache: CacheFile, system: String) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? fs.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? fs.writeData(data, to: cacheURL(system: system), options: .atomic)
    }
}

/// Searches the libretro-thumbnails file names for the game's system. A
/// match is the exact image name, which the libretro agent then fetches,
/// so a title spelled differently from the file ("Time Crisis 2" vs
/// "Time Crisis II (USA)") still finds its pictures.
struct LibretroIndexMatchSource: MatchSearchSource {
    let thumbnails: LibretroThumbnailsAgent
    let index: LibretroThumbnailIndex

    var displayName: String { thumbnails.displayName }

    func supports(_ game: GameDefinition) -> Bool {
        thumbnails.systemDirectory(for: game) != nil
    }

    func search(_ text: String, for game: GameDefinition) async -> MatchSearchOutcome {
        guard let system = thumbnails.systemDirectory(for: game) else { return .found([]) }
        switch await index.names(system: system) {
        case .success(let names):
            return .found(TitleSearch.rank(names, query: text, titles: { [$0.name] }).map { entry in
                MatchCandidate(
                    title: entry.name,
                    detail: entry.folders.compactMap { Self.label(folder: $0) }.joined(separator: ", "),
                    sourceName: displayName,
                    matchName: entry.name,
                    agentID: thumbnails.id,
                    link: entry.folders.first.flatMap {
                        LibretroThumbnailsAgent.pageURL(system: system, folder: $0, name: entry.name)
                    }
                )
            })
        case .failure(.unreachable(let message)):
            return .failed(message)
        }
    }

    /// "Named_Boxarts" -> "Box art".
    private static func label(folder: String) -> String? {
        LibretroThumbnailsAgent.folders.first { $0.0 == folder }?.1.label
    }
}
