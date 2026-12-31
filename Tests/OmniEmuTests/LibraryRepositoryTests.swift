import Clocks
import XCTest
@testable import OmniEmu

@MainActor
final class SQLiteLibraryRepositoryTests: XCTestCase {
    private func game(_ name: String, emulator: String = "mame") -> GameDefinition {
        .fixture(shortName: name, emulatorID: emulator, mediaPath: "/roms/\(emulator)/\(name).zip")
    }

    func testNothingStoredLoadsNil() throws {
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        XCTAssertNil(repository.load())
    }

    func testEmptyScanIsStoredAsEmptyNotNil() throws {
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        repository.replaceAll(with: [], scanRevision: GameLibrary.scanRevision)
        XCTAssertEqual(repository.load(), [])
    }

    func testRoundTripKeepsOrderAndEveryField() throws {
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        let entries = [
            game("zeta"),
            .fixture(shortName: "tc2", title: "Time Crisis 2", emulatorID: "pcsx2", mediaPath: "/Volumes/media/ps2/tc2.iso", serial: "SLUS-20219", consoleKey: "ps2", consoleTitle: "PlayStation 2"),
            game("alpha"),
        ]
        repository.replaceAll(with: entries, scanRevision: GameLibrary.scanRevision)
        XCTAssertEqual(repository.load(), entries)
    }

    func testScanRevisionIsStoredWithTheEntries() throws {
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        XCTAssertNil(repository.storedScanRevision())
        repository.replaceAll(with: [game("a")], scanRevision: 7)
        XCTAssertEqual(repository.storedScanRevision(), 7)
    }

    func testImportedLegacyLibraryHasUnknownScanRevision() throws {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: URL(fileURLWithPath: "/omniemu-tests/Caches/library.json"), fs: fs)
        legacy.replaceAll(with: [game("opwolf")], scanRevision: GameLibrary.scanRevision)
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        LibraryRepositoryMigration.importLegacy(from: legacy, into: repository, fs: fs)
        XCTAssertEqual(repository.storedScanRevision(), GameLibrary.unknownScanRevision)
    }

    func testReplaceAllDropsPreviousEntries() throws {
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        repository.replaceAll(with: [game("old")], scanRevision: GameLibrary.scanRevision)
        repository.replaceAll(with: [game("new")], scanRevision: GameLibrary.scanRevision)
        XCTAssertEqual(repository.load()?.map(\.shortName), ["new"])
    }

    func testEntriesSurviveReopeningTheFile() throws {
        let dir = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? RealDisk.files.removeItem(at: dir) }
        let url = dir.appendingPathComponent("library.sqlite")
        try SQLiteLibraryRepository(fileURL: url, fs: RealDisk.files, clock: DateClockImpl()).replaceAll(with: [game("kept")], scanRevision: GameLibrary.scanRevision)
        XCTAssertEqual(try SQLiteLibraryRepository(fileURL: url, fs: RealDisk.files, clock: DateClockImpl()).load()?.map(\.shortName), ["kept"])
    }

    func testUnreadableFileIsQuarantinedAndReplaced() throws {
        let dir = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? RealDisk.files.removeItem(at: dir) }
        try RealDisk.files.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("library.sqlite")
        try RealDisk.files.writeData(Data(repeating: 0x42, count: 4096), to: url, options: [])

        let repository = SQLiteLibraryRepository.openOrRecover(at: url, fs: RealDisk.files, clock: DateClockImpl())
        XCTAssertNil(repository.load())
        repository.replaceAll(with: [game("fresh")], scanRevision: GameLibrary.scanRevision)
        XCTAssertEqual(repository.load()?.map(\.shortName), ["fresh"])
        let names = try RealDisk.files.names(in: dir)
        XCTAssertTrue(names.contains { $0.hasPrefix("library.sqlite.corrupt-") }, "old file kept aside: \(names)")
    }
}

@MainActor
final class LibraryRepositoryMigrationTests: XCTestCase {
    private let legacyURL = URL(fileURLWithPath: "/omniemu-tests/Caches/library.json")

    func testImportsLegacyJSONOnceAndRemovesIt() throws {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: legacyURL, fs: fs)
        legacy.replaceAll(with: [.fixture(shortName: "opwolf")], scanRevision: GameLibrary.scanRevision)
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())

        LibraryRepositoryMigration.importLegacy(from: legacy, into: repository, fs: fs)

        XCTAssertEqual(repository.load()?.map(\.shortName), ["opwolf"])
        XCTAssertFalse(fs.fileExists(atPath: legacyURL.path))
    }

    func testStoredLibraryWinsOverLegacyJSON() throws {
        let fs = FakeFS()
        let legacy = JSONLibraryRepository(fileURL: legacyURL, fs: fs)
        legacy.replaceAll(with: [.fixture(shortName: "stale")], scanRevision: GameLibrary.scanRevision)
        let repository = try SQLiteLibraryRepository(clock: DateClockImpl())
        repository.replaceAll(with: [.fixture(shortName: "current")], scanRevision: GameLibrary.scanRevision)

        LibraryRepositoryMigration.importLegacy(from: legacy, into: repository, fs: fs)

        XCTAssertEqual(repository.load()?.map(\.shortName), ["current"])
    }
}
