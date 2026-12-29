import Foundation

/// Neo Geo games come as ROM sets with short names ("mslug"). Their titles,
/// years and makers are in a table bundled with OmniEmu, made from FinalBurn
/// Neo's own list of sets.
@MainActor
final class NeoGeoGameFactsImpl: GameFactsSource {
    private let table: URL?
    private let files: FileReading
    private lazy var sets = Self.read(table, from: files)

    init(table: URL?, files: FileReading) {
        self.table = table
        self.files = files
    }

    func facts(fileName: String) -> GameFacts {
        sets[fileName.lowercased()] ?? GameFacts()
    }

    /// One set per line: name, title, year and maker, separated by tabs.
    private static func read(_ table: URL?, from files: FileReading) -> [String: GameFacts] {
        guard let table, let data = try? files.readData(from: table),
              let text = String(data: data, encoding: .utf8) else { return [:] }
        return text.split(separator: "\n").reduce(into: [:]) { sets, line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4 else { return }
            sets[fields[0]] = GameFacts(title: FileNameTags.removing(from: fields[1]), year: fields[2], publisher: fields[3])
        }
    }
}
