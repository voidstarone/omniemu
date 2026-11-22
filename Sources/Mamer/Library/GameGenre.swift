import Foundation

/// Maps raw emulator category strings onto the coarse genre buckets shown in
/// the filter UI. Sources are MAME categories ("Fighter / Versus"), libretro
/// RDB genres ("Action", "Fighting") and DuckStation GameDB genres
/// ("Role-Playing", "Simulation"). Shared by the desktop sidebar and the
/// cabinet chip strips.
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
        ("Pinball", ["pinball"]),
        ("Music", ["rhythm", "music"]),
        ("Quiz", ["quiz"]),
        ("Casino", ["casino"]),
        ("Board", ["board"]),
        ("Billiards", ["billiards"]),
        ("Adventure", ["adventure"]),
        ("RPG", ["rpg", "role-playing", "role playing", "role"]),
        ("Strategy", ["strategy", "tactics", "simulation", "sim"]),
        ("Action", ["action"]),
    ]

    /// Every bucket the filter UI and Get Info panel offer, in display order.
    static let allBuckets: [String] = buckets.map(\.bucket) + ["Other"]

    /// The fighting bucket name; controller derivation uses it to award
    /// the Fight Stick bucket to fighters regardless of button count.
    static let fighting = "Fighting"

    /// "Fighter / Versus" -> "Fighting"; "Role-Playing" -> "RPG"; anything
    /// unknown or absent -> "Other".
    static func bucket(for category: String?) -> String {
        guard let category, !category.isEmpty else { return "Other" }
        // Split on every separator the metadata sources use: MAME "/",
        // RDB "Action - Fighting", GameDB "Simulation", em/en dashes.
        let segments = category
            .split(whereSeparator: { "/-–—,&:".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        for entry in buckets where segments.contains(where: entry.keys.contains) {
            return entry.bucket
        }
        return "Other"
    }
}
