import Foundation
import SQLite3

/// Serial/title to genre lookups from DuckStation's GameDB (games.db), which
/// ships inside the app bundle. Read-only SQLite access through the system
/// libsqlite3; the database file stays owned by DuckStation.
@MainActor
final class DuckStationGameDB {
    private let candidates: [URL]

    init(candidates: [URL]) {
        self.candidates = candidates
    }

    /// Candidates derived from a configured emulator executable, covering
    /// both app-bundle and directory installs.
    nonisolated static func standardCandidates(executable: String) -> [URL] {
        let binary = URL(fileURLWithPath: executable)
        let dir = binary.deletingLastPathComponent()
        var candidates = [
            dir.appendingPathComponent("database/games.db"),
            dir.appendingPathComponent("databases/games.db"),
            dir.appendingPathComponent("../Resources/database/games.db"),
            dir.appendingPathComponent("../Resources/databases/games.db"),
        ]
        let home = FileManager.default.homeDirectoryForCurrentUser
        candidates.append(home.appendingPathComponent("Library/Application Support/DuckStation/database/games.db"))
        return candidates.map { $0.standardizedFileURL }
    }

    /// Genre for a disc serial ("SLUS-01234") or display title. Serial match
    /// wins; title matching is case-insensitive, exact first then prefix
    /// (GameDB titles carry region suffixes like " (USA)").
    func genre(serial: String?, title: String?) -> String? {
        guard let db = openDatabase() else { return nil }
        defer { sqlite3_close(db) }

        let serialValue = serial?.uppercased() ?? ""
        let titleValue = title ?? ""
        guard !serialValue.isEmpty || !titleValue.isEmpty else { return nil }

        let sql = """
            SELECT genre FROM games
            WHERE code = ?1 OR lower(title) = lower(?2) OR lower(title) LIKE lower(?2) || '%'
            ORDER BY CASE WHEN code = ?1 THEN 0 WHEN lower(title) = lower(?2) THEN 1 ELSE 2 END
            LIMIT 1
            """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, serialValue, -1, transient)
        sqlite3_bind_text(statement, 2, titleValue, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else { return nil }
        let genre = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
        return genre.isEmpty ? nil : genre
    }

    /// Opens the first candidate database that has a `genre` column, so a
    /// schema drift in a newer DuckStation degrades to nil instead of a
    /// query error. sqlite3_open_v2 with SQLITE_OPEN_READONLY on a
    /// directory returns an error, which skips bad candidates safely.
    private func openDatabase() -> OpaquePointer? {
        for candidate in candidates {
            var db: OpaquePointer?
            let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
            guard sqlite3_open_v2(candidate.path, &db, flags, nil) == SQLITE_OK, let db else { continue }
            if hasGenreColumn(db) {
                return db
            }
            sqlite3_close(db)
        }
        return nil
    }

    private func hasGenreColumn(_ db: OpaquePointer) -> Bool {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(games)", -1, &statement, nil) == SQLITE_OK else {
            return false
        }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 1) else { continue }
            if String(cString: text) == "genre" {
                return true
            }
        }
        return false
    }
}
