import Foundation

/// Which version of a game a dump's file name says it is. Revisions, dump
/// tags and languages do not make another one: a region, a disc, or being a
/// demo does.
struct GameVersion: Equatable, Sendable {
    private static let unfinishedPattern = #"(?i)\b(demo|beta|proto|prototype|sample|preview|trial|kiosk|taikenban)\b"#
    private static let changedPattern = #"(?i)\b(hack|pirate|unl|translated|translation|t-[a-z]+|t\+[a-z]+)\b"#

    private let regions: Set<String>
    /// Of the serial, for a name without a region.
    private let serialRegion: GameRegion?
    private let disc: Int
    private let isUnfinished: Bool
    private let isChanged: Bool

    init(file: URL) {
        let name = file.deletingPathExtension().lastPathComponent
        let tags = FileNameTags.tags(in: name)
        func isTagged(_ pattern: String) -> Bool {
            tags.contains { $0.range(of: pattern, options: .regularExpression) != nil }
        }
        regions = Set(tags.flatMap { $0.components(separatedBy: ",") }.compactMap(DiscNaming.region(ofTag:)))
        serialRegion = regions.isEmpty ? DiscSerial.fromFilename(name).flatMap(GameRegion.init(serial:)) : nil
        disc = DiscNaming.discNumber(in: name) ?? 1
        isUnfinished = isTagged(Self.unfinishedPattern)
        isChanged = isTagged(Self.changedPattern)
    }
}
