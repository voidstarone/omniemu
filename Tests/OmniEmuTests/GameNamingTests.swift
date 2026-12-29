import XCTest
@testable import OmniEmu

final class GameNamingTests: XCTestCase {
    private func game(_ shortName: String, mediaPath: String, emulatorID: String = "mame") -> GameDefinition {
        .fixture(shortName: shortName, emulatorID: emulatorID, mediaPath: mediaPath)
    }

    // MARK: - Duplicate suffix stripping

    // MARK: - Region tags

    func testRegionWithAndWithoutExtension() {
        XCTAssertEqual(DiscNaming.region(in: "Point Blank (USA).chd"), "USA")
        XCTAssertEqual(DiscNaming.region(in: "Point Blank (USA)"), "USA")
        XCTAssertEqual(DiscNaming.region(in: "Tekken 3 (Europe) (Disc 1).iso"), "Europe")
        XCTAssertNil(DiscNaming.region(in: "Point Blank.chd"))
        XCTAssertNil(DiscNaming.region(in: "hotd"))
    }

    func testShortRegionTagsReadAsRedumpRegions() {
        XCTAssertEqual(DiscNaming.region(in: "BloodRayne (EU).chd"), "Europe")
        XCTAssertEqual(DiscNaming.region(in: "God Hand (US).chd"), "USA")
        XCTAssertEqual(DiscNaming.prettify("Devil May Cry (EU)"), "Devil May Cry")
    }

    func testStripsBrowserDuplicateSuffix() {
        XCTAssertEqual(GameDefinition.duplicateStripped("hotd(1)"), "hotd")
        XCTAssertEqual(GameDefinition.duplicateStripped("hotd (1)"), "hotd")
        XCTAssertEqual(GameDefinition.duplicateStripped("hotd (1) (2)"), "hotd")
        XCTAssertEqual(GameDefinition.duplicateStripped("Metal Gear Solid 3 (2)"), "Metal Gear Solid 3")
    }

    func testLeavesOrdinaryNamesAlone() {
        XCTAssertNil(GameDefinition.duplicateStripped("hotd"))
        XCTAssertNil(GameDefinition.duplicateStripped("Sonic (USA)"))
        XCTAssertNil(GameDefinition.duplicateStripped("Pac-Man (Japan) 2"))
        XCTAssertNil(GameDefinition.duplicateStripped("(1)"))
    }

    // MARK: - Disc naming

    func testDiscNamingStripsDuplicateSuffixThenRegion() {
        XCTAssertEqual(DiscNaming.prettify("Metal Gear Solid 3 (USA) (1)"), "Metal Gear Solid 3")
        XCTAssertEqual(DiscNaming.prettify("hotd (2)"), "Hotd")
        XCTAssertEqual(DiscNaming.prettify("Final_Fantasy_X (1)"), "Final Fantasy X")
    }

    func testDiscNamingKeepsMultiDiscTags() {
        XCTAssertEqual(DiscNaming.prettify("Final Fantasy VII (Disc 1)"), "Final Fantasy VII (Disc 1)")
        XCTAssertEqual(DiscNaming.prettify("Metal Gear Solid 3 (Disc 2) (USA)"), "Metal Gear Solid 3 (Disc 2)")
    }

    func testDiscNamingStripsExtendedRegionTags() {
        XCTAssertEqual(DiscNaming.prettify("Foo (Brazil)"), "Foo")
        XCTAssertEqual(DiscNaming.prettify("Beyond Good & Evil HD [NPUB30394]"), "Beyond Good & Evil HD")
        XCTAssertEqual(DiscNaming.prettify("Foo (SLUS-20915) (USA)"), "Foo")
        XCTAssertEqual(DiscNaming.prettify("Foo (Poland) (Disc 1)"), "Foo (Disc 1)")
    }

    // MARK: - Favorite id migration

    func testFavoriteIDsAreNormalizedOnLoad() {
        XCTAssertEqual(FavoriteStore.normalized("mame:hotd(1)"), "mame:hotd")
        XCTAssertEqual(FavoriteStore.normalized("mame:hotd"), "mame:hotd")
        XCTAssertEqual(FavoriteStore.normalized("pcsx2:Gran Turismo 4"), "pcsx2:Gran Turismo 4")
    }

    // MARK: - Dedupe prefers the real file

    func testDedupePrefersRealSetFileOverBrowserDuplicate() {
        let entries = [
            game("hotd", mediaPath: "/roms/hotd(1).zip"),
            game("hotd", mediaPath: "/roms/hotd.zip"),
        ]

        let result = GameLibrary.deduped(entries)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].mediaURL.path, "/roms/hotd.zip")
    }

    func testDedupeKeepsFirstExactFileWhenBothMatch() {
        let entries = [
            game("pacman", mediaPath: "/vol/roms/pacman.zip"),
            game("pacman", mediaPath: "/docs/roms/pacman.zip"),
        ]

        let result = GameLibrary.deduped(entries)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].mediaURL.path, "/vol/roms/pacman.zip")
    }

    func testDedupeKeepsDuplicateWhenNoExactFileExists() {
        let entries = [
            game("hotd", mediaPath: "/roms/hotd(1).zip"),
            game("hotd", mediaPath: "/roms/hotd (2).zip"),
        ]

        let result = GameLibrary.deduped(entries)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].mediaURL.path, "/roms/hotd(1).zip")
    }
}
