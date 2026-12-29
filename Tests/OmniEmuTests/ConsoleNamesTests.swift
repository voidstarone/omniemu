import XCTest
@testable import OmniEmu

final class ConsoleNamesTests: XCTestCase {
    private func name(_ key: String, _ region: ConsoleNameRegion) -> String {
        ConsoleNames(region: region).name(of: ConsoleCatalog.console(forKey: key))
    }

    func testConsolesGoByTheNameOfTheirMarket() {
        XCTAssertEqual(name("genesis", .northAmerica), "Sega Genesis")
        XCTAssertEqual(name("genesis", .europe), "Sega Mega Drive")
        XCTAssertEqual(name("genesis", .japan), "Sega Mega Drive")
        XCTAssertEqual(name("nes", .europe), "NES")
        XCTAssertEqual(name("nes", .japan), "Famicom")
        XCTAssertEqual(name("snes", .japan), "Super Famicom")
        XCTAssertEqual(name("snes", .southKorea), "Super Comboy")
        XCTAssertEqual(name("pce", .northAmerica), "TurboGrafx-16")
        XCTAssertEqual(name("pce", .japan), "PC Engine")
        XCTAssertEqual(name("segacd", .brazil), "Sega CD")
        XCTAssertEqual(name("segacd", .europe), "Sega Mega-CD")
        XCTAssertEqual(name("psx", .japan), "PlayStation")
    }

    /// A console added to the catalog needs a name here to be translated.
    func testEveryCatalogConsoleIsNamed() {
        let marker = "not a name"
        for console in ConsoleCatalog.all {
            let unnamed = ConsoleCatalog.Console(key: console.key, title: marker)
            XCTAssertNotEqual(ConsoleNames.standard.name(of: unnamed), marker, console.key)
        }
    }

    func testUnknownConsolesKeepTheirTitle() {
        XCTAssertEqual(name("c64", .japan), "C64")
    }

    func testMacRegionPicksTheMarket() {
        let markets: [String: ConsoleNameRegion] = [
            "US": .northAmerica, "CA": .northAmerica, "MX": .northAmerica, "BR": .brazil, "JP": .japan,
            "TW": .japan, "KR": .southKorea, "DE": .europe, "GB": .europe, "AU": .europe,
        ]
        for (region, market) in markets {
            XCTAssertEqual(ConsoleNameRegion(macRegion: Locale.Region(region)), market, region)
        }
        XCTAssertEqual(ConsoleNameRegion(macRegion: nil), .northAmerica)
    }

    func testTheUsersChoiceBeatsTheMacsRegion() {
        let naming = ConsoleNaming(macRegion: .europe)
        var config = AppConfig(
            emulators: [], disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false,
            thumbnailSystems: [:], recoil: nil, sindenBorder: nil, paths: .fixture,
            configDirectory: AppPaths.fixture.supportDirectory
        )
        XCTAssertEqual(naming.names(for: config).region, .europe)
        config.consoleNameRegion = .japan
        XCTAssertEqual(naming.names(for: config).region, .japan)
    }

    func testAnUnknownRegionInTheConfigIsDropped() throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["consoleNameRegion": "atlantis"], format: .xml, options: 0
        )
        XCTAssertNil(try PropertyListDecoder.forConfig().decode(AppConfig.self, from: data).consoleNameRegion)
    }

    func testGamesShowTheRegionalNameEverywhereTheyShowTheConsole() {
        let game = GameDefinition(
            shortName: "sonic", title: "Sonic", year: nil, publisher: nil, systemKey: "retroarch:genesis",
            systemTitle: "Sega Genesis", emulatorID: "retroarch", mediaURL: URL(fileURLWithPath: "/sonic.md"),
            consoleKey: "genesis", consoleTitle: "Sega Genesis"
        ).named(by: ConsoleNames(region: .europe))
        XCTAssertEqual(game.consoleTitle, "Sega Mega Drive")
        XCTAssertEqual(game.systemTitle, "Sega Mega Drive")
        let facet = LibraryFilter.facets(for: [game]).first { $0.name == .console }
        XCTAssertEqual(facet?.options.map(\.title), ["Sega Mega Drive"])
        XCTAssertEqual(facet?.options.map(\.id), ["genesis"])
    }

    /// An arcade board's own name is not the console's.
    func testArcadeBoardsKeepTheirName() {
        let game = GameDefinition(
            shortName: "mslug", title: "Metal Slug", year: nil, publisher: nil, systemKey: "mame:neogeo",
            systemTitle: "Neo Geo MVS", emulatorID: "mame", mediaURL: URL(fileURLWithPath: "/mslug.zip"),
            consoleKey: "arcade", consoleTitle: "Arcade"
        ).named(by: ConsoleNames(region: .japan))
        XCTAssertEqual(game.systemTitle, "Neo Geo MVS")
    }

    func testControllersFollowTheConsole() throws {
        let pad = try XCTUnwrap(ConsoleControllerCatalog.controller(forConsoleKey: "genesis"))
        XCTAssertEqual(pad.displayName(in: .northAmerica), "Sega Genesis Three-Button Pad")
        XCTAssertEqual(pad.displayName(in: .europe), "Mega Drive Three-Button Pad")
    }

    func testSearchKnowsNamesFromOtherRegions() {
        let games = [
            GameDefinition.fixture(emulatorID: "retroarch", mediaPath: "/a.nes", consoleKey: "nes"),
            GameDefinition.fixture(emulatorID: "retroarch", mediaPath: "/b.sfc", consoleKey: "snes"),
        ]
        XCTAssertEqual(LibrarySearchQuery("famicom", platformsIn: games).platforms, ["nes"])
        XCTAssertEqual(LibrarySearchQuery("sfc", platformsIn: games).platforms, ["snes"])
    }

    @MainActor
    func testPlatformsAreSortedByTheNameShown() {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        draft.load(platforms: ["genesis", "sms", "pce"].map { PlatformConfig(key: $0) }, emulators: [], picks: [:])
        XCTAssertEqual(draft.platforms.map(draft.title(of:)), ["Sega Genesis", "Sega Master System", "TurboGrafx-16"])
        draft.consoleNames = ConsoleNames(region: .europe)
        XCTAssertEqual(draft.platforms.map(draft.title(of:)), ["PC Engine", "Sega Master System", "Sega Mega Drive"])
    }
}
