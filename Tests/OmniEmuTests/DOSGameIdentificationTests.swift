import Clocks
import GameContents
import XCTest
@testable import OmniEmu

// MARK: - Fixtures

/// Builds zip archives in memory: stored (uncompressed) entries, so the
/// sizes and CRCs the directory records are those of the bytes given.
enum ZipFixture {
    struct Entry {
        let name: String
        let data: Data
        var utf8 = false
    }

    /// Little-endian byte writer: long `+` chains defeat the type checker.
    private struct Writer {
        var data = Data()
        mutating func u16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        mutating func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        mutating func bytes(_ value: Data) { data.append(value) }
    }

    static func make(_ entries: [Entry], comment: String = "", zip64End: Bool = false) -> Data {
        var local = Writer()
        var directory = Writer()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(local.data.count)
            let flags: UInt16 = entry.utf8 ? 0x0800 : 0
            local.u32(0x0403_4B50)
            for value in [20, flags, 0, 0, 0] as [UInt16] { local.u16(value) }
            for value in [crc, size, size] { local.u32(value) }
            local.u16(UInt16(name.count))
            local.u16(0)
            local.bytes(name)
            local.bytes(entry.data)

            directory.u32(0x0201_4B50)
            for value in [20, 20, flags, 0, 0, 0] as [UInt16] { directory.u16(value) }
            for value in [crc, size, size] { directory.u32(value) }
            for value in [UInt16(name.count), 0, 0, 0, 0] as [UInt16] { directory.u16(value) }
            directory.u32(0)
            directory.u32(offset)
            directory.bytes(name)
        }
        var archive = Writer(data: local.data + directory.data)
        let count = UInt16(entries.count)
        if zip64End {
            let recordOffset = UInt64(archive.data.count)
            archive.u32(0x0606_4B50)
            archive.u64(44)
            archive.u16(45)
            archive.u16(45)
            archive.u32(0)
            archive.u32(0)
            for value in [UInt64(count), UInt64(count), UInt64(directory.data.count), UInt64(local.data.count)] { archive.u64(value) }
            archive.u32(0x0706_4B50)
            archive.u32(0)
            archive.u64(recordOffset)
            archive.u32(1)
            archive.u32(0x0605_4B50)
            for value in [0, 0, 0xFFFF, 0xFFFF] as [UInt16] { archive.u16(value) }
            archive.u32(0xFFFF_FFFF)
            archive.u32(0xFFFF_FFFF)
        } else {
            archive.u32(0x0605_4B50)
            for value in [0, 0, count, count] as [UInt16] { archive.u16(value) }
            archive.u32(UInt32(directory.data.count))
            archive.u32(UInt32(local.data.count))
        }
        let commentBytes = Data(comment.utf8)
        archive.u16(UInt16(commentBytes.count))
        archive.bytes(commentBytes)
        return archive.data
    }

    static func read(_ archive: Data) -> ZipCentralDirectory.Read {
        let bytes = [UInt8](archive)
        return { offset, count in
            guard offset <= UInt64(bytes.count) else { return nil }
            let start = Int(offset)
            return Array(bytes[start ..< min(bytes.count, start + count)])
        }
    }

}

let sampleDOSDat = """
clrmamepro (
\tname "DOS"
\textensions "bat|com|exe|ima|img"
)

game (
\tname "Abuse"
\tgenre "Action"
\treleaseyear "1995"
\tdeveloper "Crack dot Com"
\trom ( name "ABUSE.EXE" size 4 crc 11111111 )
)

game (
\tname "Elder Scrolls, The: Arena"
\tgenre "Role-playing (RPG)"
\treleaseyear "1994"
\tdeveloper "Bethesda Softworks"
\trom ( name "ARENA.BAT" size 10 crc 0000ABCD )
)

game (
\tname "Elder Scrolls, The: Arena"
\tgenre "Role-playing (RPG)"
\treleaseyear "2004"
\tdeveloper "Bethesda Softworks"
\trom ( name "Disk 1.ima" size 368640 crc 2222ABCD )
)

game (
\tname "No Files"
\tgenre "Action"
)
"""

// MARK: - Zip central directory

final class ZipCentralDirectoryTests: XCTestCase {
    func testListsFilesWithSizesAndCRCsAndSkipsFolders() {
        let archive = ZipFixture.make([
            .init(name: "GTA8/", data: Data()),
            .init(name: "GTA8/GTA.BAT", data: Data("cd gtados".utf8)),
            .init(name: "GTA8\\GTADOS\\K.EXE", data: Data([1, 2, 3])),
        ], comment: "made on a Mac")

        let members = ZipCentralDirectory.members(fileSize: UInt64(archive.count), read: ZipFixture.read(archive))

        XCTAssertEqual(members, [
            ZipMember(path: ["GTA8", "GTA.BAT"], size: 9, crc32: CRC32.checksum(Data("cd gtados".utf8))),
            ZipMember(path: ["GTA8", "GTADOS", "K.EXE"], size: 3, crc32: CRC32.checksum(Data([1, 2, 3]))),
        ])
    }

    func testReadsTheZip64EndRecord() {
        let archive = ZipFixture.make([.init(name: "QUAKE.EXE", data: Data("quake".utf8))], zip64End: true)

        let members = ZipCentralDirectory.members(fileSize: UInt64(archive.count), read: ZipFixture.read(archive))

        XCTAssertEqual(members?.map(\.path), [["QUAKE.EXE"]])
    }

    func testFindsTheEndRecordBeforeALongComment() {
        let archive = ZipFixture.make([.init(name: "WOLF3D.EXE", data: Data([3]))], comment: String(repeating: "x", count: 20000))

        let members = ZipCentralDirectory.members(fileSize: UInt64(archive.count), read: ZipFixture.read(archive))

        XCTAssertEqual(members?.map(\.path), [["WOLF3D.EXE"]])
    }

    func testDecodesUTF8Names() {
        let archive = ZipFixture.make([.init(name: "Café/JEU.EXE", data: Data([7]), utf8: true)])

        let members = ZipCentralDirectory.members(fileSize: UInt64(archive.count), read: ZipFixture.read(archive))

        XCTAssertEqual(members?.first?.path, ["Café", "JEU.EXE"])
    }

    func testNotAZipIsNil() {
        let junk = Data(repeating: 0x41, count: 300)
        XCTAssertNil(ZipCentralDirectory.members(fileSize: UInt64(junk.count), read: ZipFixture.read(junk)))
        XCTAssertNil(ZipCentralDirectory.members(fileSize: 4, read: ZipFixture.read(Data([1, 2, 3, 4]))))
    }

    func testReaderReadsAnArchiveOnDisk() throws {
        let directory = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try RealDisk.files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? RealDisk.files.removeItem(at: directory) }
        let url = directory.appendingPathComponent("abuse.zip")
        try RealDisk.files.writeData(ZipFixture.make([.init(name: "ABUSE.EXE", data: Data("abus".utf8))]), to: url, options: [])

        XCTAssertEqual(ZipDirectoryReaderImpl().members(ofArchive: url)?.map(\.size), [4])
        XCTAssertNil(ZipDirectoryReaderImpl().members(ofArchive: directory.appendingPathComponent("missing.zip")))
    }

    func testCRC32MatchesTheStandardCheckValue() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(CRC32.checksum(Data()), 0)
    }
}

// MARK: - Dat

final class DOSDatParserTests: XCTestCase {
    func testParsesReleasesAndTheirFiles() {
        let index = DOSDatParser.parse(sampleDOSDat)

        XCTAssertEqual(index.games.count, 3, "a game without files identifies nothing")
        XCTAssertEqual(index.games[0], DOSDatGame(
            title: "Abuse",
            year: "1995",
            developer: "Crack dot Com",
            genre: "Action",
            files: [DOSFileKey(name: "ABUSE.EXE", size: 4, crc32: 0x1111_1111)]
        ))
        XCTAssertEqual(index.games[2].files, [DOSFileKey(name: "DISK 1.IMA", size: 368_640, crc32: 0x2222_ABCD)])
    }

    func testLooksFilesUpByNameSizeAndCRC() {
        let index = DOSDatParser.parse(sampleDOSDat)

        XCTAssertEqual(index.game(for: DOSFileKey(name: "abuse.exe", size: 4, crc32: 0x1111_1111))?.title, "Abuse")
        XCTAssertNil(index.game(for: DOSFileKey(name: "ABUSE.EXE", size: 5, crc32: 0x1111_1111)))
        XCTAssertNil(index.game(for: DOSFileKey(name: "ABUSE.EXE", size: 4, crc32: 0x1111_1112)))
        XCTAssertNil(index.game(for: DOSFileKey(name: "ABUSE2.EXE", size: 4, crc32: 0x1111_1111)))
    }

    func testTheIndexSurvivesTheDiskCache() throws {
        let index = DOSDatParser.parse(sampleDOSDat)

        let decoded = try JSONDecoder().decode(DOSGameIndex.self, from: JSONEncoder().encode(index))

        XCTAssertEqual(decoded.games, index.games)
        XCTAssertEqual(decoded.game(for: DOSFileKey(name: "ARENA.BAT", size: 10, crc32: 0xABCD))?.year, "1994")
    }

    func testDatGenresLandInSensibleBuckets() {
        XCTAssertEqual(GameGenre.bucket(for: "Role-playing (RPG)"), "RPG")
        XCTAssertEqual(GameGenre.bucket(for: "Action"), "Action")
        XCTAssertEqual(GameGenre.bucket(for: "Strategy"), "Strategy")
        XCTAssertEqual(GameGenre.bucket(for: "Simulation"), "Strategy")
        XCTAssertEqual(GameGenre.bucket(for: "Racing"), "Racing")
        XCTAssertEqual(GameGenre.bucket(for: "Quiz"), "Quiz")
        XCTAssertEqual(GameGenre.bucket(for: "Educational"), "Other")
    }
}

// MARK: - Database

final class DOSGameDatabaseTests: XCTestCase {
    func testDownloadsOnceAndThenAnswersFromTheCache() async {
        let fs = FakeFS()
        let http = StubHTTPClient([DOSGameDatabaseImpl.url.absoluteString: .ok(Data(sampleDOSDat.utf8))])
        let database = DOSGameDatabaseImpl(cacheDirectory: URL(fileURLWithPath: "/cache"), http: http, fs: fs, clock: DateClockImpl())

        let before = await database.cachedIndex()
        XCTAssertNil(before, "the scan never downloads")
        XCTAssertTrue(http.requestedURLs.isEmpty)

        await database.refresh()
        let afterRefresh = await database.cachedIndex()
        XCTAssertEqual(afterRefresh?.games.count, 3)

        // A new instance (the next app run) reads the disk copy.
        let offline = DOSGameDatabaseImpl(cacheDirectory: URL(fileURLWithPath: "/cache"), http: StubHTTPClient(), fs: fs, clock: DateClockImpl())
        let cached = await offline.cachedIndex()
        XCTAssertEqual(cached?.games.first?.title, "Abuse")
        XCTAssertEqual(http.requestedURLs.count, 1)
    }

    func testAFailedDownloadLeavesNoIndex() async {
        let database = DOSGameDatabaseImpl(cacheDirectory: URL(fileURLWithPath: "/cache"), http: StubHTTPClient(), fs: FakeFS(), clock: DateClockImpl())
        let index = await database.index()
        XCTAssertNil(index)
    }
}

/// A dat ready in memory, or none.
struct FakeDOSGameDatabase: DOSGameDatabase {
    var stored: DOSGameIndex?
    func cachedIndex() async -> DOSGameIndex? { stored }
    func index() async -> DOSGameIndex? { stored }
}
