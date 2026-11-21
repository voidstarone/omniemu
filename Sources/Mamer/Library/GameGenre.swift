import Foundation

/// Maps raw emulator category strings (MAME's "Fighter / Versus") onto the
/// coarse genre buckets shown in the filter UI. Shared by the desktop
/// sidebar and the cabinet chip strips.
enum GameGenre {
    private static let buckets: [(bucket: String, keys: Set<String>)] = [
        ("Fighting", ["fighter", "versus"]),
        ("Shooter", ["shooter", "gun"]),
        ("Sports", ["sports"]),
        ("Racing", ["driving", "racing", "race"]),
        ("Platform", ["platform", "run jump"]),
        ("Puzzle", ["puzzle", "drop"]),
        ("Maze", ["maze"]),
        ("Beat 'em Up", ["beat 'em up", "brawler"]),
        ("Pinball", ["pinball"]),
        ("Music", ["rhythm", "music"]),
        ("Quiz", ["quiz"]),
        ("Casino", ["casino"]),
        ("Board", ["board"]),
        ("Billiards", ["billiards"]),
    ]

    /// Every bucket the filter UI and Get Info panel offer, in display order.
    static let allBuckets: [String] = buckets.map(\.bucket) + ["Other"]

    /// "Fighter / Versus" -> "Fighting"; anything unknown or absent -> "Other".
    static func bucket(for category: String?) -> String {
        guard let category else { return "Other" }
        let primary = category
            .split(separator: "/").first?
            .trimmingCharacters(in: .whitespaces)
            .lowercased() ?? ""
        for entry in buckets where entry.keys.contains(primary) {
            return entry.bucket
        }
        return "Other"
    }
}
