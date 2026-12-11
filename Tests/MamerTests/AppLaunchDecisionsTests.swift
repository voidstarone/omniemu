import XCTest
@testable import mamer

final class AppLaunchDecisionsTests: XCTestCase {
    // MARK: - MAME probe game

    func testProbePrefersAMAMELightGunGame() {
        let games: [GameDefinition] = [
            .fixture(shortName: "ff7", emulatorID: "duckstation", isLightGun: true),
            .fixture(shortName: "pacman"),
            .fixture(shortName: "lethalen", isLightGun: true),
        ]

        XCTAssertEqual(MAMEProbeGame.choose(from: games), "lethalen")
    }

    func testProbeFallsBackToAnyMAMEGame() {
        let games: [GameDefinition] = [
            .fixture(shortName: "ff7", emulatorID: "duckstation"),
            .fixture(shortName: "pacman"),
        ]

        XCTAssertEqual(MAMEProbeGame.choose(from: games), "pacman")
    }

    func testProbeNeedsAScannedMAMEGame() {
        XCTAssertNil(MAMEProbeGame.choose(from: [.fixture(shortName: "ff7", emulatorID: "duckstation")]))
        XCTAssertNil(MAMEProbeGame.choose(from: []))
    }

    // MARK: - Missing volumes prompt

    private func volume(_ name: String, games: Int, bios: Int) -> LibraryVolume {
        LibraryVolume(
            name: name,
            rootPath: "/Volumes/\(name)",
            uuid: nil,
            isNetwork: false,
            gameCount: games,
            biosCount: bios,
            lastSeen: Date(timeIntervalSince1970: 0)
        )
    }

    func testTitleIsSingularForOneVolume() {
        XCTAssertEqual(MissingVolumesMessage.title(count: 1), "Connect the game volume")
        XCTAssertEqual(MissingVolumesMessage.title(count: 2), "Connect the game volumes")
    }

    func testLineCountsGamesAndBIOS() {
        XCTAssertEqual(MissingVolumesMessage.line(for: volume("media", games: 12, bios: 3)), "• media (12 games, 3 BIOS files)")
        XCTAssertEqual(MissingVolumesMessage.line(for: volume("media", games: 4, bios: 0)), "• media (4 games)")
        XCTAssertEqual(MissingVolumesMessage.line(for: volume("media", games: 0, bios: 0)), "• media")
    }

    func testBodyListsEveryVolume() {
        let body = MissingVolumesMessage.body(for: [volume("a", games: 1, bios: 0), volume("b", games: 2, bios: 0)])

        XCTAssertTrue(body.contains("• a (1 games)\n• b (2 games)"))
        XCTAssertTrue(body.hasPrefix("Games on the following volumes are unavailable:"))
    }
}
