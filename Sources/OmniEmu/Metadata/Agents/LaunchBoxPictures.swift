import Foundation

/// One of LaunchBox's images of a game.
struct LaunchBoxPicture: Codable, Equatable, Sendable {
    let kind: ArtworkKind
    /// LaunchBox's name of the market; empty when it gives none.
    let region: String
    let file: String
}

/// Where LaunchBox keeps the image files its database names.
enum LaunchBoxImages {
    /// Nil for a name that is not a plain file name: the names come from a
    /// download, and none may lead out of a folder.
    static func url(named name: String) -> URL? {
        guard name.wholeMatch(of: /[A-Za-z0-9_-]+\.[A-Za-z]+/) != nil else { return nil }
        return URL(string: "https://images.launchbox-app.com/\(name)")
    }
}

/// Which of a game's images the index keeps. LaunchBox lists up to dozens
/// for one game; a few of each kind are plenty.
struct LaunchBoxPictureSelection {
    private struct Rule {
        let kind: ArtworkKind
        let limit: Int
        /// Packaging differs by market, and one image of each will do.
        var onePerRegion = false
    }

    private static let rules: [String: Rule] = [
        "Box - Front": Rule(kind: .boxart, limit: 12, onePerRegion: true),
        "Box - Back": Rule(kind: .boxBack, limit: 12, onePerRegion: true),
        "Box - Spine": Rule(kind: .boxSpine, limit: 12, onePerRegion: true),
        "Poster": Rule(kind: .poster, limit: 1),
        "Advertisement Flyer - Front": Rule(kind: .flyer, limit: 3, onePerRegion: true),
        "Screenshot - Gameplay": Rule(kind: .snap, limit: 4),
        "Screenshot - Game Title": Rule(kind: .title, limit: 1),
        "Fanart - Background": Rule(kind: .background, limit: 2),
    ]

    private(set) var pictures: [LaunchBoxPicture] = []

    /// Keeps the image unless its type is of no use or there are enough.
    mutating func add(type: String, region: String, file: String) {
        guard let rule = Self.rules[type] else { return }
        let same = pictures.filter { $0.kind == rule.kind }
        guard same.count < rule.limit, !(rule.onePerRegion && same.contains { $0.region == region }) else { return }
        pictures.append(LaunchBoxPicture(kind: rule.kind, region: region, file: file))
    }
}
