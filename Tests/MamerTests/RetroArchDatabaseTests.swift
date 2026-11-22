import XCTest
@testable import mamer

final class RetroArchDatabaseTests: XCTestCase {
    private let fixture = """
        Sony - PlayStation 2
        {
        \tgame (
        \t\tname "Time Crisis II (USA)"
        \t\tdescription "Time Crisis II (USA)"
        \t\trom ( name "Time Crisis II (USA).bin" size 1234 crc 8ab9c0de md5 f00d )
        \t\tgenre "Shooter"
        \t)
        \tgame (
        \t\tname "Tekken Tag Tournament (USA)"
        \t\tdescription "Tekken Tag Tournament (USA)"
        \t\trom ( name "Tekken Tag Tournament (USA).bin" size 5678 crc 0x11223344 md5 cafe )
        \t\tgenre "Action - Fighting"
        \t)
        }
        """

    func testParsesEntries() {
        let database = RetroArchDatabase.parse(fixture)
        XCTAssertEqual(database.entries.count, 2)
        XCTAssertEqual(database.entries[0].name, "Time Crisis II (USA)")
        XCTAssertEqual(database.entries[0].romName, "Time Crisis II (USA).bin")
        XCTAssertEqual(database.entries[0].crc, "8ab9c0de")
        XCTAssertEqual(database.entries[0].genre, "Shooter")
        XCTAssertEqual(database.entries[1].crc, "11223344")
        XCTAssertEqual(database.entries[1].genre, "Action - Fighting")
    }

    func testParseIgnoresNonGameLines() {
        let database = RetroArchDatabase.parse("some header\nnot a game ( line\n)\nname \"outside\"\n")
        XCTAssertTrue(database.entries.isEmpty)
    }

    func testGenreLookupByCRC() {
        let database = RetroArchDatabase.parse(fixture)
        XCTAssertEqual(
            database.genre(forName: "Anything", romFileName: nil, crc32: "8AB9C0DE|crc"),
            "Shooter"
        )
        XCTAssertEqual(
            database.genre(forName: "Anything", romFileName: nil, crc32: "0x11223344"),
            "Action - Fighting"
        )
    }

    func testGenreLookupByRomFileName() {
        let database = RetroArchDatabase.parse(fixture)
        XCTAssertEqual(
            database.genre(forName: "Anything", romFileName: "Time Crisis II (USA).bin", crc32: nil),
            "Shooter"
        )
        XCTAssertEqual(
            database.genre(forName: "Anything", romFileName: "Time Crisis II (USA)", crc32: nil),
            "Shooter",
            "extensionless rom names match too"
        )
    }

    func testGenreLookupByName() {
        let database = RetroArchDatabase.parse(fixture)
        XCTAssertEqual(
            database.genre(forName: "Tekken Tag Tournament (USA)", romFileName: nil, crc32: nil),
            "Action - Fighting"
        )
    }

    func testGenreLookupMissReturnsNil() {
        let database = RetroArchDatabase.parse(fixture)
        XCTAssertNil(database.genre(forName: "No Such Game", romFileName: "nope.bin", crc32: "ffffffff"))
    }

    @MainActor
    func testStoreFindsDatabaseAlongsideResources() throws {
        let fs = FakeFS()
        let executable = "/Applications/RetroArch.app/Contents/MacOS/RetroArch"
        let rdbURL = URL(fileURLWithPath: "/Applications/RetroArch.app/Contents/Resources/database/rdb/Sony - PlayStation 2.rdb")
        try fs.writeData(Data(fixture.utf8), to: rdbURL, options: .atomic)

        let store = RetroArchDatabaseStore(executable: executable, fs: fs)
        let database = store.database(named: "Sony - PlayStation 2.lpl")
        XCTAssertEqual(
            database?.genre(forName: "Anything", romFileName: "Time Crisis II (USA).bin", crc32: nil),
            "Shooter"
        )
    }

    @MainActor
    func testStoreReturnsNilWhenDatabaseMissing() {
        let fs = FakeFS()
        let store = RetroArchDatabaseStore(executable: "/Applications/RetroArch.app/Contents/MacOS/RetroArch", fs: fs)
        XCTAssertNil(store.database(named: "Sony - PlayStation 2.lpl"))
        XCTAssertNil(store.database(named: ""))
    }

    func testStandardDirectoriesCoverBundleLayouts() {
        let dirs = RetroArchDatabaseStore.standardDirectories(
            executable: "/Applications/RetroArch.app/Contents/MacOS/RetroArch"
        )
        XCTAssertEqual(dirs[0].path, "/Applications/RetroArch.app/Contents/MacOS")
        XCTAssertEqual(dirs[1].path, "/Applications/RetroArch.app/Contents/Resources")
        XCTAssertEqual(dirs[2].path, "/Applications/RetroArch.app/Resources")
    }
}
