import XCTest
@testable import OmniEmu

final class PlayerSlotAssignerTests: XCTestCase {
    func testUnidentifiedGunsFillPlayersInOrder() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [nil, nil, nil]), [1, 2, 3])
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: []), [])
    }

    func testIdentifiedPlayersAreKept() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [2, 1]), [2, 1])
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [2, nil]), [2, 1])
    }

    /// Regression: the single-pass loop gave the first (unidentified) gun
    /// player 1 positionally and bumped the gun identified as player 1 to
    /// player 2, although the persisted assignment is meant to win.
    func testIdentifiedGunBeatsEarlierUnidentifiedGun() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [nil, 1]), [2, 1])
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [nil, nil, 1]), [2, 3, 1])
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [nil, 2, nil, 1]), [3, 2, 4, 1])
    }

    func testConflictingIdentitiesKeepTheFirstAndRefillTheRest() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [1, 1]), [1, 2])
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [2, 2, nil]), [2, 1, 3])
    }

    func testIdentityBeyondGunCountIsKeptAndOthersFillFromOne() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [4, nil]), [4, 1])
    }

    func testNonPositiveIdentityCountsAsUnknown() {
        XCTAssertEqual(PlayerSlotAssigner.assign(identifiedPlayers: [0, -1]), [1, 2])
    }

    func testPlayersAreAlwaysDistinct() {
        let players = PlayerSlotAssigner.assign(identifiedPlayers: [nil, 3, 3, nil, 1, nil])
        XCTAssertEqual(Set(players).count, players.count)
        XCTAssertEqual(players, [2, 3, 4, 5, 1, 6])
    }
}
