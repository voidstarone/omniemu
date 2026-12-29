import Foundation

/// Maps raw emulator category strings onto the coarse genre buckets shown in
/// the filter UI. Sources are MAME categories ("Fighter / Versus"), libretro
/// RDB genres ("Action", "Fighting"), DuckStation GameDB genres
/// ("Role-Playing", "Simulation"), GameTDB ("Action, First-Person
/// Shooter"), LaunchBox ("Action; Platform") and IGDB ("Real Time Strategy
/// (RTS)"). Shared by the desktop sidebar and the cabinet chip strips.
enum GameGenre {
    /// Bucket priority: specific genres first so "Action - Fighting" lands in
    /// Fighting, and the umbrella Action bucket only catches plain "Action".
    private static let buckets: [(bucket: String, keys: Set<String>)] = [
        ("Fighting", ["fighter", "versus", "fighting"]),
        ("Shooter", ["shooter", "gun", "shoot'em up", "shoot em up", "shmup"]),
        ("Sports", ["sports", "sport"]),
        ("Racing", ["driving", "racing", "race"]),
        ("Platform", ["platform", "platformer", "run jump"]),
        ("Puzzle", ["puzzle", "drop"]),
        ("Maze", ["maze"]),
        ("Beat 'em Up", ["beat 'em up", "beat em up", "brawler"]),
        // Its own bucket, ahead of Adventure and Action: "Action, Horror"
        // is a horror game. Shooters stay shooters ("Horror, Shooter").
        ("Horror", ["horror"]),
        ("Pinball", ["pinball"]),
        ("Music", ["rhythm", "music"]),
        ("Quiz", ["quiz"]),
        ("Casino", ["casino"]),
        ("Board", ["board", "board game"]),
        ("Billiards", ["billiards"]),
        ("Adventure", ["adventure", "click", "novel"]),
        ("RPG", ["rpg", "role-playing", "role playing", "role"]),
        ("Strategy", ["strategy", "tactics", "tactical", "simulation", "simulator", "sim"]),
        ("Action", ["action"]),
    ]

    /// Every bucket the filter UI and Get Info panel offer, in display order.
    static let allBuckets: [String] = buckets.map(\.bucket) + ["Other"]

    /// The fighting bucket name; controller derivation uses it to award
    /// the Fight Stick bucket to fighters regardless of button count.
    static let fighting = "Fighting"

    /// What the screens call a bucket. The buckets' own names are ids: they
    /// are saved in Get Info overrides and stay English.
    static func title(ofBucket bucket: String) -> String {
        titles[bucket].map { String(localized: $0) } ?? bucket
    }

    private static let titles: [String: LocalizedStringResource] = [
        // Not the platform a game runs on.
        "Platform": LocalizedStringResource("genre.platform", defaultValue: "Platform"),
        "Fighting": "Fighting", "Shooter": "Shooter", "Sports": "Sports", "Racing": "Racing",
        "Puzzle": "Puzzle", "Maze": "Maze", "Beat 'em Up": "Beat 'em Up", "Horror": "Horror", "Pinball": "Pinball",
        "Music": "Music", "Quiz": "Quiz", "Casino": "Casino", "Board": "Board", "Billiards": "Billiards",
        "Adventure": "Adventure", "RPG": "RPG", "Strategy": "Strategy", "Action": "Action", "Other": "Other",
    ]

    /// "Fighter / Versus" -> "Fighting"; "Role-Playing" -> "RPG"; anything
    /// unknown or absent -> "Other".
    static func bucket(for category: String?) -> String {
        guard let category, !category.isEmpty else { return "Other" }
        // Split on every separator the metadata sources use: MAME "/",
        // RDB "Action - Fighting", GameDB "Simulation", em/en dashes,
        // GameTDB and IGDB commas, LaunchBox semicolons. Parenthesized
        // abbreviations ("(RTS)") go first.
        let segments = category
            .replacingOccurrences(of: #"\([^)]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { "/-–—,;&:".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        for entry in buckets where segments.contains(where: { matches($0, keys: entry.keys) }) {
            return entry.bucket
        }
        return "Other"
    }

    /// The segment is a key, or ends in one: "person shooter" (from
    /// "First-Person Shooter") and "action rpg" name their genre last.
    /// MAME's "Shooter Scrolling" ends in a style, not a genre, and keeps
    /// its old bucket.
    private static func matches(_ segment: String, keys: Set<String>) -> Bool {
        if keys.contains(segment) { return true }
        guard let last = segment.split(separator: " ").last, last.count < segment.count else { return false }
        return keys.contains(String(last))
    }
}
