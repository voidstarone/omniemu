import XCTest
@testable import OmniEmu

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

    // MARK: - Title lookup

    private let releases = """
    SLES-51474:
      name: "BloodRayne"
      region: "PAL-M4"
    SLUS-20461:
      name: "BloodRayne"
      region: "NTSC-U"
    SLED-50359:
      name: "Devil May Cry [Demo]"
      region: "PAL-E"
    SLES-50357:
      name: "Devil May Cry"
      region: "PAL-G"
    SLES-50358:
      name: "Devil May Cry" # Redump note
      region: "PAL-M5"
    SLPM-65038:
      name: "Devil May Cry"
      name-sort: "でびる めい くらい"
      name-en: "Devil May Cry"
      region: "NTSC-J"
    SLUS-20216:
      name: "Devil May Cry"
      region: "NTSC-U"
    SLES-50592:
      name: "The Operative - No One Lives Forever"
      region: "PAL-M5"
    SLPM-66550:
      name: "GOD HAND"
      name-en: "God Hand"
      region: "NTSC-J"
    """

    private func index() -> GameIndexStore.Index {
        GameIndexStore.Index(entries: GameIndexStore.parseEntries(releases) ?? [])
    }

    func testParsesRegionAndEnglishName() {
        let entry = GameIndexStore.parseEntries(releases)?.first { $0.serial == "SLPM-66550" }
        XCTAssertEqual(entry, .init(serial: "SLPM-66550", name: "GOD HAND", nameEN: "God Hand", region: "NTSC-J"))
    }

    func testTitleMatchIgnoresCaseAndTags() {
        XCTAssertEqual(index().serial(title: "Bloodrayne (Eu)", region: "Europe"), "SLES-51474")
        XCTAssertEqual(index().serial(title: "BloodRayne", region: "USA"), "SLUS-20461")
    }

    func testPrefersMultiLanguageReleaseWithinRegion() {
        XCTAssertEqual(index().serial(title: "Devil May Cry", region: "Europe"), "SLES-50358")
        XCTAssertEqual(index().serial(title: "Devil May Cry", region: "Japan"), "SLPM-65038")
    }

    func testNoRegionPrefersUSRelease() {
        XCTAssertEqual(index().serial(title: "Devil May Cry", region: nil), "SLUS-20216")
    }

    func testFallsBackToOtherRegion() {
        XCTAssertEqual(index().serial(title: "God Hand", region: "USA"), "SLPM-66550")
    }

    func testIgnoresLeadingArticleAndPunctuation() {
        XCTAssertEqual(index().serial(title: "Operative, The - No One Lives Forever", region: "Europe"), "SLES-50592")
    }

    func testUnknownTitleHasNoSerial() {
        XCTAssertNil(index().serial(title: "Devil May Cry 2", region: "USA"))
    }
}
