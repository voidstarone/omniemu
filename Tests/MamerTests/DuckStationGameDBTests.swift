import XCTest
import SQLite3
@testable import mamer

final class DuckStationGameDBTests: XCTestCase {
    /// Builds a small games.db-shaped fixture through the same libsqlite3
    /// the reader uses, so no pre-made binary fixture is committed.
    private func makeDatabase(genreColumn: Bool = true) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-duck-\(UUID().uuidString).db")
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
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertEqual(db.genre(serial: "slus-01234", title: nil), "Shooter")
    }

    @MainActor
    func testGenreByTitleExactAndPrefix() throws {
        let url = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertEqual(db.genre(serial: nil, title: "tekken 3 (usa)"), "Fighting")
        XCTAssertEqual(db.genre(serial: nil, title: "Rayman"), "Action - Platform")
    }

    // MARK: - gamedb.yaml serial resolution

    /// Builds a gamedb.yaml-shaped fixture. Real files hold two entries per
    /// line of interest: a serial key at column zero, then saveName.
    private func makeGameDBYaml() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-duck-\(UUID().uuidString).yaml")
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
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    @MainActor
    func testSerialByTitleAndRegion() throws {
        let url = try makeGameDBYaml()
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertEqual(db.serial(title: "Point Blank", region: "USA"), "SLUS-00481")
        XCTAssertEqual(db.serial(title: "Point Blank", region: "Europe"), "SLES-01137")
    }

    @MainActor
    func testSerialByTitlePrefixWhenRegionUnknown() throws {
        let url = try makeGameDBYaml()
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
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
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertEqual(db.genre(serial: "SCUS-94163", title: "Time Crisis (USA)"), "Fighting")
    }

    @MainActor
    func testMissReturnsNil() throws {
        let url = try makeDatabase()
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertNil(db.genre(serial: "SLUS-00000", title: "No Such Game"))
        XCTAssertNil(db.genre(serial: nil, title: nil))
    }

    @MainActor
    func testMissingGenreColumnDegradesToNil() throws {
        let url = try makeDatabase(genreColumn: false)
        defer { try? FileManager.default.removeItem(at: url) }

        let db = DuckStationGameDB(candidates: [url])
        XCTAssertNil(db.genre(serial: "SLUS-01234", title: nil))
    }

    @MainActor
    func testMissingDatabaseFileDegradesToNil() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-duck-missing-\(UUID().uuidString).db")
        let db = DuckStationGameDB(candidates: [url])
        XCTAssertNil(db.genre(serial: "SLUS-01234", title: "Time Crisis"))
    }

    func testStandardCandidatesCoverBundleLayouts() {
        let candidates = DuckStationGameDB.standardCandidates(
            executable: "/Applications/DuckStation.app/Contents/MacOS/duckstation-qt"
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
}
