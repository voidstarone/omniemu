import XCTest
@testable import mamer

@MainActor
final class SQLiteLibraryRepositoryTests: XCTestCase {
    private func game(_ name: String, emulator: String = "mame") -> GameDefinition {
        .fixture(shortName: name, emulatorID: emulator, mediaPath: "/roms/\(emulator)/\(name).zip")
    }

    func testNothingStoredLoadsNil() throws {
        let repository = try SQLiteLibraryRepository()
        XCTAssertNil(repository.load())
    }

    func testEmptyScanIsStoredAsEmptyNotNil() throws {
        let repository = try SQLiteLibraryRepository()
        repository.replaceAll(with: [])
        XCTAssertEqual(repository.load(), [])
    }

    func testRoundTripKeepsOrderAndEveryField() throws {
        let repository = try SQLiteLibraryRepository()
        let entries = [
            game("zeta"),
            .fixture(shortName: "tc2", title: "Time Crisis 2", emulatorID: "pcsx2", mediaPath: "/Volumes/media/ps2/tc2.iso", serial: "SLUS-20219", consoleKey: "ps2", consoleTitle: "PlayStation 2"),
            game("alpha"),
        ]
        repository.replaceAll(with: entries)
        XCTAssertEqual(repository.load(), entries)
    }

    func testReplaceAllDropsPreviousEntries() throws {
        let repository = try SQLiteLibraryRepository()
        repository.replaceAll(with: [game("old")])
        repository.replaceAll(with: [game("new")])
        XCTAssertEqual(repository.load()?.map(\.shortName), ["new"])
    }

    func testEntriesSurviveReopeningTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.sqlite")
        try SQLiteLibraryRepository(fileURL: url).replaceAll(with: [game("kept")])
        XCTAssertEqual(try SQLiteLibraryRepository(fileURL: url).load()?.map(\.shortName), ["kept"])
    }

    func testUnreadableFileIsQuarantinedAndReplaced() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("library.sqlite")
        try Data(repeating: 0x42, count: 4096).write(to: url)

        let repository = SQLiteLibraryRepository.openOrRecover(at: url, fs: DefaultFileSystem())
        XCTAssertNil(repository.load())
        repository.replaceAll(with: [game("fresh")])
        XCTAssertEqual(repository.load()?.map(\.shortName), ["fresh"])
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("library.sqlite.corrupt-") }, "old file kept aside: \(names)")
    }
}

@MainActor
final class LibraryRepositoryMigrationTests: XCTestCase {
    private let legacyURL = URL(fileURLWithPath: "/mamer-tests/Caches/library.json")

    func testImportsLegacyJSONOnceAndRemovesIt() throws {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: legacyURL, fs: fs)
        legacy.replaceAll(with: [.fixture(shortName: "opwolf")])
        let repository = try SQLiteLibraryRepository()

        LibraryRepositoryMigration.importLegacy(from: legacy, into: repository, fs: fs)

        XCTAssertEqual(repository.load()?.map(\.shortName), ["opwolf"])
        XCTAssertFalse(fs.fileExists(atPath: legacyURL.path))
    }

    func testStoredLibraryWinsOverLegacyJSON() throws {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: legacyURL, fs: fs)
        legacy.replaceAll(with: [.fixture(shortName: "stale")])
        let repository = try SQLiteLibraryRepository()
        repository.replaceAll(with: [.fixture(shortName: "current")])

        LibraryRepositoryMigration.importLegacy(from: legacy, into: repository, fs: fs)

        XCTAssertEqual(repository.load()?.map(\.shortName), ["current"])
    }
}
