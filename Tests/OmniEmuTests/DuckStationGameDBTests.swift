import XCTest
import SQLite3
@testable import OmniEmu

final class DuckStationGameDBTests: XCTestCase {
    /// Builds a small games.db-shaped fixture through the same libsqlite3
    /// the reader uses, so no pre-made binary fixture is committed.
    private func makeDatabase(genreColumn: Bool = true) throws -> URL {
        let url = RealDisk.files.temporaryDirectory
            .appendingPathComponent("omniemu-duck-\(UUID().uuidString).db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        guard let db else { throw NSError(domain: "test", code: 1) }

        let schema = genreColumn
            ? "CREATE TABLE games (id INTEGER PRIMARY KEY, code TEXT, title TEXT, region TEXT, genre TEXT)"
            : "CREATE TABLE games (id INTEGER PRIMARY KEY, code TEXT, title TEXT)"
        try exec(db, schema)
        if genreColumn {
            try exec(db, "INSERT INTO games (code, title, region, genre) VALUES ('SLUS-01234', 'Time Crisis (USA)', 'NTSC-U', 'Shooter')")
            try exec(db, "INSERT INTO games (code, title, region, genre) VALUES ('SCUS-94163', 'Tekken 3 (USA)', 'NTSC-U', 'Fighting')")
            try exec(db, "INSERT INTO games (code, title, region, genre) VALUES ('SLES-01137', 'Rayman (Europe)', 'PAL', 'Action - Platform')")
        } else {
            try exec(db, "INSERT INTO games (code, title) VALUES ('SLUS-01234', 'Time Crisis (USA)')")
            try exec(db, "INSERT INTO games (code, title) VALUES ('SCUS-94163', 'Tekken 3 (USA)')")
        }
        return url
    }

    private func exec(_ db: OpaquePointer, _ sql: String) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw NSError(domain: "test", code: 2)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw NSError(domain: "test", code: 3)
        }
    }

    @MainActor
    func testGenreBySerial() throws {
        let url = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertEqual(db.genre(serial: "slus-01234", title: nil), "Shooter")
    }

    @MainActor
    func testGenreByTitleExactAndPrefix() throws {
        let url = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertEqual(db.genre(serial: nil, title: "tekken 3 (usa)"), "Fighting")
        XCTAssertEqual(db.genre(serial: nil, title: "Rayman"), "Action - Platform")
    }

    // MARK: - gamedb.yaml serial resolution

    /// Builds a gamedb.yaml-shaped fixture. Real files hold two entries per
    /// line of interest: a serial key at column zero, then saveName.
    private func makeGameDBYaml() throws -> URL {
        let url = RealDisk.files.temporaryDirectory
            .appendingPathComponent("omniemu-duck-\(UUID().uuidString).yaml")
        let yaml = """
        SLUS-00481:
          name: "Point Blank"
          saveName: "Point Blank (USA)"
          controllers:
            - DigitalController
            - GunCon
        SLES-01137:
          name: "Point Blank"
          saveName: "Point Blank (Europe) (En,Fr,De)"
        SCUS-94163:
          name: "Tekken 3"
          saveName: "Tekken 3 (USA)"
        """
        try RealDisk.files.writeData(Data(yaml.utf8), to: url, options: [])
        return url
    }

    @MainActor
    func testControllersBySerial() throws {
        let url = try makeGameDBYaml()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertEqual(db.controllers(serial: "slus-00481"), ["DigitalController", "GunCon"])
        XCTAssertNil(db.controllers(serial: "SCUS-94163"))
    }

    func testControllersParserIgnoresOtherLists() {
        let controllers = DuckStationGameDB.parseControllers(from: """
        SLUS-00293:
          controllers:
            - DigitalController
            - Justifier
          metadata:
            languages:
              - English
        """)
        XCTAssertEqual(controllers, ["SLUS-00293": ["DigitalController", "Justifier"]])
    }

    @MainActor
    func testSerialByTitleAndRegion() throws {
        let url = try makeGameDBYaml()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertEqual(db.serial(title: "Point Blank", region: "USA"), "SLUS-00481")
        XCTAssertEqual(db.serial(title: "Point Blank", region: "Europe"), "SLES-01137")
    }

    @MainActor
    func testSerialByTitlePrefixWhenRegionUnknown() throws {
        let url = try makeGameDBYaml()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNotNil(db.serial(title: "Tekken 3", region: nil))
        XCTAssertNil(db.serial(title: "Unknown Game", region: nil))
        XCTAssertNil(db.serial(title: nil, region: "USA"))
    }

    @MainActor
    func testSerialIndexParserSkipsNonSerialKeysAndNestedLines() {
        var index: [String: String] = [:]
        DuckStationGameDB.parseSerialIndex(from: """
        SLUS-00481:
          name: "Point Blank"
          saveName: "Point Blank (USA)"
          metadata:
            publisher: "Namco"
        not-a-serial:
          saveName: "Ignored"
        """, into: &index)
        XCTAssertEqual(index, ["point blank (usa)": "SLUS-00481"])
    }

    @MainActor
    func testSerialBeatsTitle() throws {
        let url = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertEqual(db.genre(serial: "SCUS-94163", title: "Time Crisis (USA)"), "Fighting")
    }

    @MainActor
    func testMissReturnsNil() throws {
        let url = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNil(db.genre(serial: "SLUS-00000", title: "No Such Game"))
        XCTAssertNil(db.genre(serial: nil, title: nil))
    }

    @MainActor
    func testMissingGenreColumnDegradesToNil() throws {
        let url = try makeDatabase(genreColumn: false)
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNil(db.genre(serial: "SLUS-01234", title: nil))
    }

    @MainActor
    func testMissingDatabaseFileDegradesToNil() {
        let url = RealDisk.files.temporaryDirectory
            .appendingPathComponent("omniemu-duck-missing-\(UUID().uuidString).db")
        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNil(db.genre(serial: "SLUS-01234", title: "Time Crisis"))
    }

    func testStandardCandidatesCoverBundleLayouts() {
        let candidates = DuckStationGameDB.standardCandidates(
            executable: "/Applications/DuckStation.app/Contents/MacOS/duckstation-qt",
            home: FakeFS().homeDirectory
        )
        XCTAssertEqual(
            candidates[0].path,
            "/Applications/DuckStation.app/Contents/MacOS/database/games.db"
        )
        XCTAssertEqual(
            candidates[2].path,
            "/Applications/DuckStation.app/Contents/Resources/database/games.db"
        )
    }

    // MARK: - Ambiguous prefix matches

    /// Regression: the prefix fallback returned whichever matching entry
    /// Dictionary iteration produced first, so "Point Blank" resolved to
    /// the US or the PAL disc at random per process.
    @MainActor
    func testSerialByTitlePrefixIsNilWhenSeveralDiscsMatch() throws {
        let url = try makeGameDBYaml()
        defer { try? RealDisk.files.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNil(db.serial(title: "Point Blank", region: nil), "US and Europe discs both match: ambiguous")
        XCTAssertEqual(db.serial(title: "Tekken 3", region: nil), "SCUS-94163", "a single match still resolves")
    }

    func testUniquePrefixMatchRequiresExactlyOneDistinctSerial() {
        let index = [
            "point blank (usa)": "SLUS-00481",
            "point blank (europe) (en,fr,de)": "SLES-01137",
            "point blank 2 (usa)": "SLUS-00796",
            "tekken 3 (usa)": "SCUS-94163",
            "tekken 3 (usa) (rev 1)": "SCUS-94163",
        ]

        XCTAssertNil(DuckStationGameDB.uniquePrefixMatch(for: "point blank", in: index))
        XCTAssertEqual(DuckStationGameDB.uniquePrefixMatch(for: "point blank 2", in: index), "SLUS-00796")
        XCTAssertEqual(
            DuckStationGameDB.uniquePrefixMatch(for: "tekken 3", in: index),
            "SCUS-94163",
            "several save names of one disc are not ambiguous"
        )
        XCTAssertNil(DuckStationGameDB.uniquePrefixMatch(for: "unknown", in: index))
    }

    // MARK: - Connection reuse

    /// Repeated lookups go through the one cached connection and its
    /// prepared statement, which must be reset between games. (Caching
    /// itself is pinned by the probed-once test below; SQLite does not
    /// promise reads from an unlinked file, so that is not relied on.)
    @MainActor
    func testConnectionIsOpenedOnceAndReused() throws {
        let url = try makeDatabase()
        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        addTeardownBlock { try? RealDisk.files.removeItem(at: url) }
        XCTAssertEqual(db.genre(serial: "SLUS-01234", title: nil), "Shooter")
        XCTAssertEqual(db.genre(serial: "SCUS-94163", title: nil), "Fighting")
        XCTAssertEqual(db.genre(serial: nil, title: "Rayman"), "Action - Platform")
    }

    /// A missing database is probed once: a file that appears afterwards
    /// is not picked up by the same instance.
    @MainActor
    func testMissingDatabaseIsNotReprobedPerGame() throws {
        let url = RealDisk.files.temporaryDirectory
            .appendingPathComponent("omniemu-duck-late-\(UUID().uuidString).db")
        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        XCTAssertNil(db.genre(serial: "SLUS-01234", title: nil))

        let created = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: created) }
        try RealDisk.files.moveItem(at: created, to: url)
        defer { try? RealDisk.files.removeItem(at: url) }

        XCTAssertNil(db.genre(serial: "SLUS-01234", title: nil))
    }

    @MainActor
    func testRepeatedLookupsStayCorrectAcrossSerialAndTitle() throws {
        let url = try makeDatabase()
        defer { try? RealDisk.files.removeItem(at: url) }
        let db = DuckStationGameDB(candidates: [url], files: RealDisk.files)
        for _ in 0..<3 {
            XCTAssertEqual(db.genre(serial: "SLUS-01234", title: nil), "Shooter")
            XCTAssertEqual(db.genre(serial: nil, title: "tekken 3"), "Fighting")
            XCTAssertNil(db.genre(serial: "SLXX-00000", title: "Unknown Game"))
        }
    }

    func testStandardCandidatesUseTheInjectedHome() {
        let candidates = DuckStationGameDB.standardCandidates(
            executable: "/Applications/DuckStation.app/Contents/MacOS/duckstation-qt",
            home: URL(fileURLWithPath: "/fake/home", isDirectory: true)
        )
        XCTAssertEqual(
            candidates.last?.path,
            "/fake/home/Library/Application Support/DuckStation/database/games.db"
        )
    }
}
