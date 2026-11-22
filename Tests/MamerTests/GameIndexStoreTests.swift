import XCTest
@testable import mamer

final class GameIndexStoreTests: XCTestCase {
    func testParsesSerialEntries() {
        let yaml = """
        SCAJ-20112:
          name: "Fatal Frame II: Crimson Butterfly"
          region: "NTSC-Unk"
        SLUS-20915:
          name: "Time Crisis 3"
          compat: 5
        """

        let titles = GameIndexStore.parse(yaml)
        XCTAssertEqual(titles?["SCAJ-20112"], "Fatal Frame II: Crimson Butterfly")
        XCTAssertEqual(titles?["SLUS-20915"], "Time Crisis 3")
    }

    func testIgnoresNonSerialTopLevelKeys() {
        let yaml = """
        Settings:
          name: "not a game"
        SLUS-20915:
          name: "Time Crisis 3"
        """

        let titles = GameIndexStore.parse(yaml)
        XCTAssertEqual(titles?.count, 1)
        XCTAssertEqual(titles?["SLUS-20915"], "Time Crisis 3")
    }

    func testEntriesWithoutNameAreSkipped() {
        let yaml = """
        SLUS-20915:
          region: "NTSC-U"
        """

        let titles = GameIndexStore.parse(yaml)
        XCTAssertEqual(titles, [:])
    }

    func testRejectsNonYAMLText() {
        XCTAssertNil(GameIndexStore.parse("just some text"))
    }
}
