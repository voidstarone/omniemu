import XCTest
@testable import OmniEmu

final class MetadataFetchScopeTests: XCTestCase {
    private func incomplete(_ games: [GameDefinition], matched: Set<String> = [], images: Set<String> = []) -> [String] {
        MetadataFetchScope.incomplete(
            games,
            isMatched: { matched.contains($0.shortName) },
            hasImage: { images.contains($0.shortName) }
        ).map(\.shortName)
    }

    func testOnlyGamesMissingAMatchOrAnImageAreFetched() {
        let games = ["done", "noImage", "noMatch", "neither"].map { GameDefinition.fixture(shortName: $0) }

        let result = incomplete(games, matched: ["done", "noImage"], images: ["done", "noMatch"])

        XCTAssertEqual(result, ["noImage", "noMatch", "neither"])
    }

    func testBiosSetsAreNeverFetched() {
        let bios = GameDefinition.fixture(shortName: "neogeo", isBios: true)

        XCTAssertEqual(incomplete([bios]), [])
    }

    func testGamesWithoutAPlayerCountAreFoundButNotBiosSets() {
        let counted = GameDefinition.fixture(shortName: "counted").filling(from: GameMetadata(players: 2))
        let games = [counted, .fixture(shortName: "uncounted"), .fixture(shortName: "neogeo", isBios: true)]

        XCTAssertEqual(MetadataFetchScope.missingPlayerCount(games).map(\.shortName), ["uncounted"])
    }

    func testSetNamesAndSerialsAreExactKeys() {
        XCTAssertTrue(MetadataFetchScope.hasExactKey(.fixture(shortName: "hotd", emulatorID: BackendID.mame)))
        XCTAssertTrue(MetadataFetchScope.hasExactKey(.fixture(shortName: "tc2", emulatorID: BackendID.pcsx2, serial: "SLUS-20219")))
        XCTAssertFalse(MetadataFetchScope.hasExactKey(.fixture(shortName: "duke3d", emulatorID: BackendID.dosboxStaging)))
    }
}
