import Foundation

/// libretro-thumbnails (GitHub raw): snaps, title screens and box art for
/// arcade and console platforms, keyed by game title.
struct LibretroThumbnailsAgent: ArtworkAgent {
    let id = "libretro-thumbnails"
    let displayName = "libretro Thumbnails"
    let consoleKeys: [String]? = nil
    /// "emulatorID:systemKey" -> libretro system directory, from the config.
    let thumbnailSystems: [String: String]

    private static let baseURL = "https://raw.githubusercontent.com/libretro-thumbnails"

    /// Snaps match the cell look; titles and box art fill in after.
    static let folders: [(String, ArtworkKind)] = [
        ("Named_Snaps", .snap), ("Named_Titles", .title), ("Named_Boxarts", .boxart),
    ]

    func supports(_ game: GameDefinition) -> Bool {
        systemDirectory(for: game) != nil
    }

    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard let system = systemDirectory(for: query.game) else { return [] }
        let names = Self.candidateNames(for: query)
        return Self.folders.flatMap { folder, kind in
            names.compactMap { name in
                Self.url(system: system, folder: folder, name: name).map { ArtworkCandidate(kind: kind, url: $0) }
            }
        }
    }

    private static func url(system: String, folder: String, name: String) -> URL? {
        guard let name = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(baseURL)/\(repositoryName(system: system))/master/\(folder)/\(name).png")
    }

    /// The image's page on GitHub, for a person to look at.
    static func pageURL(system: String, folder: String, name: String) -> URL? {
        guard let name = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://github.com/libretro-thumbnails/\(repositoryName(system: system))/blob/master/\(folder)/\(name).png")
    }

    /// "Sony - PlayStation 2" -> "Sony_-_PlayStation_2": the system's
    /// repository on GitHub. The directory names keep libretro's spaces;
    /// the repositories cannot.
    static func repositoryName(system: String) -> String {
        system.replacingOccurrences(of: " ", with: "_")
    }

    /// Files are keyed by title with several separator conventions; set
    /// names are the last resort.
    static func candidateNames(for query: AgentQuery) -> [String] {
        var seen = Set<String>()
        let variants = query.titles.flatMap { title in
            [
                title,
                sanitized(title),
                title.replacingOccurrences(of: ": ", with: "_ "),
                title.replacingOccurrences(of: ": ", with: " - "),
            ]
        }
        return (variants + query.setNames).filter { seen.insert($0).inserted }
    }

    /// libretro's own file naming rule: these characters become "_".
    static func sanitized(_ title: String) -> String {
        String(title.map { "&*/:`<>?\\|\"".contains($0) ? "_" : $0 })
    }

    /// The libretro system directory holding the game's images, or nil.
    func systemDirectory(for game: GameDefinition) -> String? {
        // Exact system, then the emulator-wide entry ("mame:" -> "MAME"),
        // then the console catalog, so RetroArch playlists need no config.
        thumbnailSystems[game.systemKey]
            ?? thumbnailSystems["\(game.emulatorID):"]
            ?? ConsoleCatalog.directoryName(forConsoleKey: game.consoleKey)
    }
}
