import Foundation

/// What a console's game database adds to a scanned game.
struct GameFacts: Equatable, Sendable {
    /// For games whose files are named with a code.
    var title: String?
    var serial: String?
    var year: String?
    var publisher: String?
    var genre: String?
    var players: Int?
    var playerLimit: Int?
    /// How many coin switches an arcade machine has.
    var coinSwitches: Int?
    /// Whether it is played with light guns; nil to go by its title.
    var isLightGun: Bool?
    /// The set it is a version of, and that one's title.
    var cloneOf: String?
    var cloneOfTitle: String?
    /// Raw control types, as MAME names them.
    var controls: [String] = []
    var buttons = 0
}

/// Looks a game up by its file name in one console's database.
@MainActor
protocol GameFactsSource: AnyObject {
    func facts(fileName: String) -> GameFacts
}

/// PlayStation facts from the database that ships inside DuckStation, for
/// other emulators that run the console.
@MainActor
final class DuckStationGameFactsImpl: GameFactsSource {
    private let gameDB: DuckStationGameDB

    init(gameDB: DuckStationGameDB) {
        self.gameDB = gameDB
    }

    func facts(fileName: String) -> GameFacts {
        let title = DiscNaming.prettify(fileName)
        let serial = DiscSerial.fromFilename(fileName)
            ?? gameDB.serial(title: title, region: DiscNaming.region(in: fileName))
        return gameDB.gameFacts(serial: serial, title: title)
    }
}

/// PlayStation 2 serials from the database that ships inside PCSX2, for
/// other emulators that run the console.
@MainActor
final class PCSX2GameFactsImpl: GameFactsSource {
    private let index: GameIndexStore

    init(index: GameIndexStore) {
        self.index = index
    }

    func facts(fileName: String) -> GameFacts {
        let serial = DiscSerial.fromFilename(fileName)
            ?? index.serial(title: DiscNaming.prettify(fileName), region: DiscNaming.region(in: fileName))
        return GameFacts(serial: serial)
    }
}

extension DuckStationGameDB {
    func gameFacts(serial: String?, title: String) -> GameFacts {
        let disc = facts(serial: serial, title: title)
        return GameFacts(
            serial: serial,
            year: disc.year,
            publisher: disc.publisher,
            genre: disc.genre,
            players: disc.players,
            // Two controller ports: without a multitap, two play at once.
            playerLimit: serial.flatMap { supportsMultitap(serial: $0) } == false ? 2 : nil
        )
    }
}
