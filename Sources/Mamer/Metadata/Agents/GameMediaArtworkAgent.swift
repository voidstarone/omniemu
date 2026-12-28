import Foundation

/// The art every PS3 game carries itself: the menu icon (ICON0.PNG) and
/// backdrop (PIC1.PNG) beside its PARAM.SFO, in a game folder, an
/// installed game or inside a disc image. Offline, and never mismatched,
/// so it is the fallback after the online sources.
struct GameMediaArtworkAgent: IncludedArtworkAgent {
    let id = "game-media"
    let displayName = String(localized: "Game's own art (PS3 icon)")
    let consoleKeys: [String]? = ["ps3"]

    /// Images in their order of preference; the icon identifies the game
    /// at a glance, the backdrop often carries no title.
    private static let images: [(String, ArtworkKind)] = [("ICON0.PNG", .icon), ("PIC1.PNG", .background)]

    /// The chosen copy first, then every other disc and copy the listing
    /// stands for.
    func artworkCandidates(for query: AgentQuery) -> [ArtworkCandidate] {
        guard supports(query.game) else { return [] }
        var seen = Set<URL>()
        return ([query.game.mediaURL] + query.game.media.map(\.url))
            .filter { seen.insert($0.standardizedFileURL).inserted }
            .flatMap(Self.candidates(in:))
    }

    private static func candidates(in media: URL) -> [ArtworkCandidate] {
        if media.pathExtension.lowercased() == "iso" {
            return images.compactMap { name, kind in
                DiscFileURL.make(image: media, file: "PS3_GAME/\(name)").map { ArtworkCandidate(kind: kind, url: $0) }
            }
        }
        // Disc dumps keep the files under PS3_GAME; installed games at the
        // top of their folder.
        return images.flatMap { name, kind in
            ["PS3_GAME/\(name)", name].map {
                ArtworkCandidate(kind: kind, url: media.appendingPathComponent($0))
            }
        }
    }
}
