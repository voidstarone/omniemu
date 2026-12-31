import Clocks
import Foundation
import SQLite3

/// The game library in a SQLite database (`library.sqlite` in Application
/// Support). One row per game, in library order; the full definition is
/// stored as JSON next to the columns worth querying, so adding a field to
/// `GameDefinition` needs no schema migration.
final class SQLiteLibraryRepository: LibraryRepository {
    enum DatabaseError: Error, CustomStringConvertible {
        case sqlite(operation: String, message: String)

        var description: String {
            switch self {
            case let .sqlite(operation, message): "\(operation): \(message)"
            }
        }
    }

    /// Bumped when the table layout changes; an older layout is dropped
    /// and the next scan refills it (the data is rebuilt from disk).
    private static let schemaVersion: Int32 = 1
    private static let savedAtKey = "saved_at"
    private static let scanRevisionKey = "scan_revision"
    /// Tells SQLite to copy bound text/blobs (the C macro is not imported).
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Closed in deinit, which is nonisolated; the handle is only ever used
    /// from the main actor before that.
    nonisolated(unsafe) private let db: OpaquePointer

    private let clock: DateClock

    /// Opens (creating if needed) the database at `fileURL`.
    convenience init(fileURL: URL, fs: FileWriting, clock: DateClock) throws {
        try fs.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try self.init(path: fileURL.path, clock: clock)
    }

    /// A private in-memory database; nothing outlives the instance.
    convenience init(clock: DateClock) throws {
        try self.init(path: ":memory:", clock: clock)
    }

    private init(path: String, clock: DateClock) throws {
        self.clock = clock
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            sqlite3_close_v2(handle)
            throw DatabaseError.sqlite(operation: "open \(path)", message: message)
        }
        db = handle
        do {
            try prepareSchema()
        } catch {
            sqlite3_close_v2(handle)
            throw error
        }
    }

    deinit {
        sqlite3_close_v2(db)
    }

    /// Opens the database at `fileURL`. An unreadable file is moved aside
    /// and replaced by a fresh one; if even that fails the library runs
    /// from memory this session, so launch never fails on storage.
    static func openOrRecover(at fileURL: URL, fs: FileSystem, clock: DateClock) -> LibraryRepository {
        do {
            return try SQLiteLibraryRepository(fileURL: fileURL, fs: fs, clock: clock)
        } catch {
            NSLog("GameLibrary: cannot open %@ (%@); starting a new library database", fileURL.path, String(describing: error))
        }
        CorruptFileQuarantine.quarantine(fileAt: fileURL, data: nil, fs: fs)
        for suffix in ["-wal", "-shm"] {
            try? fs.removeItem(at: URL(fileURLWithPath: fileURL.path + suffix))
        }
        do {
            return try SQLiteLibraryRepository(fileURL: fileURL, fs: fs, clock: clock)
        } catch {
            NSLog("GameLibrary: library database unavailable (%@); keeping the library in memory", String(describing: error))
            // An in-memory database only fails to open when out of memory.
            return try! SQLiteLibraryRepository(clock: clock)
        }
    }

    // MARK: - LibraryRepository

    func load() -> [GameDefinition]? {
        do {
            guard try metaValue(for: Self.savedAtKey) != nil else { return nil }
            let statement = try prepare("SELECT definition FROM games ORDER BY position")
            defer { sqlite3_finalize(statement) }
            let decoder = JSONDecoder()
            var entries: [GameDefinition] = []
            var skipped = 0
            while try step(statement, "read games") {
                let bytes = sqlite3_column_blob(statement, 0)
                let count = Int(sqlite3_column_bytes(statement, 0))
                guard let bytes, let entry = try? decoder.decode(GameDefinition.self, from: Data(bytes: bytes, count: count)) else {
                    skipped += 1
                    continue
                }
                entries.append(entry)
            }
            if skipped > 0 {
                NSLog("GameLibrary: skipped %d unreadable library rows; a rescan restores them", skipped)
            }
            return entries
        } catch {
            NSLog("GameLibrary: library load failed: %@", String(describing: error))
            return nil
        }
    }

    func storedScanRevision() -> Int? {
        do {
            return try metaValue(for: Self.scanRevisionKey).flatMap(Int.init)
        } catch {
            NSLog("GameLibrary: scan revision read failed: %@", String(describing: error))
            return nil
        }
    }

    func replaceAll(with entries: [GameDefinition], scanRevision: Int) {
        do {
            try execute("BEGIN IMMEDIATE")
            do {
                try execute("DELETE FROM games")
                try insert(entries)
                try setMetaValue(ISO8601DateFormatter().string(from: clock.now), for: Self.savedAtKey)
                try setMetaValue(String(scanRevision), for: Self.scanRevisionKey)
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw error
            }
        } catch {
            NSLog("GameLibrary: library save failed: %@", String(describing: error))
        }
    }

    // MARK: - Schema

    private func prepareSchema() throws {
        try execute("PRAGMA journal_mode = WAL")
        if try userVersion() != Self.schemaVersion {
            try execute("DROP TABLE IF EXISTS games")
            try execute("DROP TABLE IF EXISTS library_meta")
        }
        try execute("""
            CREATE TABLE IF NOT EXISTS games (
                position INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                emulator_id TEXT NOT NULL,
                title TEXT NOT NULL,
                media_path TEXT NOT NULL,
                definition BLOB NOT NULL
            )
            """)
        try execute("CREATE INDEX IF NOT EXISTS games_emulator ON games (emulator_id)")
        try execute("CREATE TABLE IF NOT EXISTS library_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        try execute("PRAGMA user_version = \(Self.schemaVersion)")
    }

    private func userVersion() throws -> Int32 {
        let statement = try prepare("PRAGMA user_version")
        defer { sqlite3_finalize(statement) }
        return try step(statement, "read user_version") ? sqlite3_column_int(statement, 0) : 0
    }

    // MARK: - Rows

    private func insert(_ entries: [GameDefinition]) throws {
        let statement = try prepare("""
            INSERT OR IGNORE INTO games (position, id, emulator_id, title, media_path, definition)
            VALUES (?, ?, ?, ?, ?, ?)
            """)
        defer { sqlite3_finalize(statement) }
        let encoder = JSONEncoder()
        for (position, entry) in entries.enumerated() {
            let definition = try encoder.encode(entry)
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, Int64(position))
            bind(entry.id, to: 2, in: statement)
            bind(entry.emulatorID, to: 3, in: statement)
            bind(entry.title, to: 4, in: statement)
            bind(entry.mediaURL.path, to: 5, in: statement)
            _ = definition.withUnsafeBytes { buffer in
                sqlite3_bind_blob(statement, 6, buffer.baseAddress, Int32(buffer.count), Self.transient)
            }
            _ = try step(statement, "insert game")
        }
    }

    private func metaValue(for key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM library_meta WHERE key = ?")
        defer { sqlite3_finalize(statement) }
        bind(key, to: 1, in: statement)
        guard try step(statement, "read meta"), let text = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: text)
    }

    private func setMetaValue(_ value: String, for key: String) throws {
        let statement = try prepare("INSERT OR REPLACE INTO library_meta (key, value) VALUES (?, ?)")
        defer { sqlite3_finalize(statement) }
        bind(key, to: 1, in: statement)
        bind(value, to: 2, in: statement)
        _ = try step(statement, "write meta")
    }

    // MARK: - SQLite helpers

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw error(sql)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw error("prepare \(sql)")
        }
        return statement
    }

    /// True while a row is available; false once the statement is done.
    private func step(_ statement: OpaquePointer, _ operation: String) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw error(operation)
        }
    }

    private func bind(_ text: String, to index: Int32, in statement: OpaquePointer) {
        sqlite3_bind_text(statement, index, text, -1, Self.transient)
    }

    private func error(_ operation: String) -> DatabaseError {
        .sqlite(operation: operation, message: String(cString: sqlite3_errmsg(db)))
    }
}
