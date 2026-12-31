import Foundation

/// How a game will likely run in the built-in player on this Mac.
struct GameOutlook: Equatable, Sendable {
    let level: CompatibilityLevel
    /// Somebody rated this very game; otherwise it is what its core is like.
    let isRated: Bool
    /// The core's list, whether or not the game is in it.
    let list: CompatibilityList?
    let coreName: String
    let speed: ExpectedSpeed
    let chipName: String?
}

/// Tells how games will run.
@MainActor
protocol GameOutlookReading: AnyObject {
    /// Nil for games the built-in player does not run.
    func outlook(for game: GameDefinition) async -> GameOutlook?
}

/// Goes by the lists bundled with OmniEmu, so nobody is told which games the
/// user has. Each list is read when a game first needs it.
@MainActor
final class GameOutlookReaderImpl: GameOutlookReading {
    private let chip: MacChip
    private let files: FileReading & Sendable
    private let location: (CompatibilityList) -> URL?
    private var tables: [String: Task<CompatibilityTable, Never>] = [:]

    init(chip: MacChip, files: FileReading & Sendable, location: @escaping (CompatibilityList) -> URL?) {
        self.chip = chip
        self.files = files
        self.location = location
    }

    func outlook(for game: GameDefinition) async -> GameOutlook? {
        guard game.emulatorID == BackendID.libretro, let core = LibretroRunChoice.core(for: game),
              let expectation = core.expectation else { return nil }
        var rating: CompatibilityLevel?
        if let list = expectation.list { rating = await table(of: list).level(of: game) }
        return GameOutlook(
            level: rating ?? expectation.level, isRated: rating != nil, list: expectation.list,
            coreName: core.displayName, speed: chip.speed(for: expectation.demand), chipName: chip.name
        )
    }

    private func table(of list: CompatibilityList) async -> CompatibilityTable {
        if let reading = tables[list.id] { return await reading.value }
        let file = location(list)
        let reading = Task { [files] in
            await BackgroundDiskWork.value {
                CompatibilityTable(text: file.flatMap { try? files.readData(from: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? "")
            }
        }
        tables[list.id] = reading
        return await reading.value
    }
}

/// One emulator's list: a line per game with its code, title and rating,
/// separated by tabs. Either of the first two may be empty.
struct CompatibilityTable: Sendable {
    private let byCode: [String: CompatibilityLevel]
    private let byTitle: [String: CompatibilityLevel]

    init(text: String) {
        var byCode: [String: CompatibilityLevel] = [:]
        var ratings: [String: [CompatibilityLevel]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 3, let level = Int(fields[2]).flatMap(CompatibilityLevel.init) else { continue }
            if !fields[0].isEmpty { byCode[Self.code(String(fields[0]))] = level }
            if !fields[1].isEmpty { ratings[Self.title(String(fields[1])), default: []].append(level) }
        }
        ratings[""] = nil
        self.byCode = byCode
        byTitle = ratings.compactMapValues(Self.usual)
    }

    /// By its serial or set name; else as the releases of the same title in
    /// other countries.
    func level(of game: GameDefinition) -> CompatibilityLevel? {
        let codes = [game.serial, game.launchName, game.mediaURL.deletingPathExtension().lastPathComponent]
        return codes.lazy.compactMap { $0 }.compactMap { byCode[Self.code($0)] }.first
            ?? [game.title, game.displayTitle].lazy.compactMap { byTitle[Self.title($0)] }.first
    }

    /// The most common one; of equally common ones the worst, so that nobody
    /// is promised too much.
    private static func usual(_ levels: [CompatibilityLevel]) -> CompatibilityLevel? {
        Dictionary(grouping: levels) { $0 }.min { ($1.value.count, $0.key) < ($0.value.count, $1.key) }?.key
    }

    /// Serials are written with and without a dash.
    private static func code(_ text: String) -> String {
        text.uppercased().replacingOccurrences(of: "-", with: "")
    }

    /// Files such as "Fable .xiso.iso" leave part of their type in the title,
    /// and lists name each disc: "Devil May Cry 2 [Dante Disc]". Other tags
    /// stay, as "[Demo]" is not the game.
    private static func title(_ text: String) -> String {
        TitleSearch.key(text.replacing(/(?i)\.xiso|\[[^\]]*\bdisc\b[^\]]*\]/, with: ""))
    }
}
