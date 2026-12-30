import XCTest
@testable import OmniEmu

final class ArcadeCabinetTests: XCTestCase {
    private func art(_ set: String, console: String = "arcade") -> String? {
        ArcadeCabinet.art(for: .fixture(emulatorID: BackendID.libretro, launchName: set, consoleKey: console))
    }

    func testTimeCrisisHasACabinetOfItsOwnAndTheOthersShareOne() {
        XCTAssertEqual(["timecris", "timecrisa", "timecrisj"].map { art($0) }, Array(repeating: "time_crisis", count: 3))
        XCTAssertEqual(art("pacman"), "upright")
        XCTAssertEqual(art("timecrs2"), "upright", "played alone")
        XCTAssertNil(art("smb", console: "nes"), "no arcade game")
    }

    func testTheUsersWordsForTheMarqueeStayWithTheGame() {
        var overrides = GameInfoOverrides()
        overrides.marqueeText = "Tom's Arcade"
        let game = GameDefinition.fixture(launchName: "pacman", consoleKey: "arcade")
        XCTAssertNil(game.marqueeText)
        let own = game.applying(overrides)
        XCTAssertEqual(own.marqueeText, "Tom's Arcade")
        XCTAssertEqual(own.filling(from: GameMetadata(year: "1999")).playedLinked().marqueeText, "Tom's Arcade")
        XCTAssertNil(game.withMarquee("  ").marqueeText)
    }

    func testMAMETellsHowManyCoinSwitchesThereAre() throws {
        let list = try XCTUnwrap(MAMEListXMLParser.parseMachines(from: Data("""
            <mame><machine name="tmnt"><input players="4" coins="4"/></machine>
            <machine name="pong"><input players="2"/></machine><machine name="sign"/></mame>
            """.utf8)))
        let sets = ArcadeSets(machines: Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) }))
        func switches(_ name: String) -> Int? { sets.machine(fileName: name).flatMap { sets.facts(of: $0).coinSwitches } }
        XCTAssertEqual(switches("tmnt"), 4)
        XCTAssertEqual(switches("pong"), 0, "MAME leaves none out")
        XCTAssertNil(switches("sign"))
    }

    func testTheCoinSwitchesOutliveTheLibraryCacheAndEdits() throws {
        let game = GameDefinition(
            shortName: "a", title: "A", year: nil, publisher: nil, systemKey: "s", systemTitle: "S", emulatorID: "e",
            mediaURL: URL(fileURLWithPath: "/a.zip"), players: 3, coinSwitches: 1
        )
        XCTAssertEqual(try JSONDecoder().decode(GameDefinition.self, from: JSONEncoder().encode(game)).coinSwitches, 1)
        XCTAssertEqual(game.filling(from: GameMetadata(year: "1999")).coinSwitches, 1)
        XCTAssertEqual(game.playedLinked().coinSwitches, 1)
    }
}
