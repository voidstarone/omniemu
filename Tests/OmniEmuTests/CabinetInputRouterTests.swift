import XCTest
@testable import OmniEmu

final class CabinetInputRouterTests: XCTestCase {
    private func game(_ name: String = "galaga") -> GameDefinition {
        GameDefinition(
            shortName: name,
            title: "Galaga",
            year: "1981",
            publisher: "Namco",
            systemKey: "mame:galaga",
            systemTitle: "Galaga",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/tmp/\(name).zip")
        )
    }

    func testButtonMapBranchesOnFilterMode() {
        let router = CabinetInputRouter()

        XCTAssertEqual(router.action(forButton: 1, filterModeActive: false), .launchSelected)
        XCTAssertEqual(router.action(forButton: 1, filterModeActive: true), .activateFilter)
        XCTAssertEqual(router.action(forButton: 2, filterModeActive: false), .enterFilterMode)
        XCTAssertEqual(router.action(forButton: 2, filterModeActive: true), .exitFilterMode)
        XCTAssertEqual(router.action(forButton: 3, filterModeActive: false), .toggleFavorite)
        XCTAssertEqual(router.action(forButton: 3, filterModeActive: true), .toggleFavorite)
        XCTAssertEqual(router.action(forButton: 8, filterModeActive: false), .exitCabinet)
        XCTAssertEqual(router.action(forButton: 99, filterModeActive: false), .none)
    }

    func testBackButtonAndCoinSlotInsertACoin() {
        let router = CabinetInputRouter()

        XCTAssertEqual(router.action(forButton: 7, filterModeActive: false), .insertCoin)
        XCTAssertEqual(router.action(forButton: 7, filterModeActive: true), .insertCoin)
        XCTAssertEqual(router.action(forPanelControl: .insertCoin, filterModeActive: false), .insertCoin)
        XCTAssertEqual(router.action(forPanelControl: .insertCoin, filterModeActive: true), .insertCoin)
    }

    func testDpadMovesImmediatelyThenRepeatsAfterInterval() {
        var router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100.1, filterModeActive: false),
            .none,
            "holding inside the repeat interval must not move again"
        )
        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100.2, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
    }

    func testNewDirectionMovesWithoutWaitingForRepeat() {
        var router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
        XCTAssertEqual(
            router.action(forDpadX: -1, y: 0, at: 100.01, filterModeActive: false),
            .moveSelection(dx: -1, dy: 0)
        )
    }

    func testGridUpEntersFilterModeOnlyWhenDirectionChanges() {
        var router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forDpadX: 0, y: 1, at: 100, filterModeActive: false),
            .enterFilterMode
        )
        // Holding up on the grid does nothing, even after the repeat interval.
        XCTAssertEqual(
            router.action(forDpadX: 0, y: 1, at: 100.5, filterModeActive: false),
            .none
        )
    }

    func testDpadInFilterModeMovesFocusWithRepeats() {
        var router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forDpadX: 0, y: -1, at: 100, filterModeActive: true),
            .moveFilterFocus(dx: 0, dy: -1)
        )
        XCTAssertEqual(
            router.action(forDpadX: 0, y: -1, at: 100.1, filterModeActive: true),
            .none
        )
        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100.2, filterModeActive: true),
            .moveFilterFocus(dx: 1, dy: 0)
        )
    }

    func testZeroDpadResetsSoSameDirectionMovesAgain() {
        var router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
        XCTAssertEqual(
            router.action(forDpadX: 0, y: 0, at: 100.05, filterModeActive: false),
            .none
        )
        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100.06, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
    }

    func testResetDpadClearsHeldDirection() {
        var router = CabinetInputRouter()
        _ = router.action(forDpadX: 1, y: 0, at: 100, filterModeActive: false)
        router.resetDpad()

        XCTAssertEqual(
            router.action(forDpadX: 1, y: 0, at: 100.01, filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
    }

    func testGunHitMapping() {
        let router = CabinetInputRouter()
        let galaga = game()

        XCTAssertEqual(router.action(forGunHit: .filterChip, selectedGame: nil), .activateFilterChip)
        XCTAssertEqual(router.action(forGunHit: .miss, selectedGame: galaga), .none)
    }

    func testGunHitOnUnselectedGameSelectsIt() {
        let router = CabinetInputRouter()
        let galaga = game()
        let other = game("other")

        XCTAssertEqual(router.action(forGunHit: .game(galaga), selectedGame: nil), .select(galaga))
        XCTAssertEqual(router.action(forGunHit: .game(galaga), selectedGame: other), .select(galaga))
    }

    func testGunHitOnSelectedGameLaunchesIt() {
        let router = CabinetInputRouter()
        let galaga = game()

        XCTAssertEqual(router.action(forGunHit: .game(galaga), selectedGame: galaga), .launch(galaga))
    }

    func testPanelSelectMatchesMouseClickSemantics() {
        let router = CabinetInputRouter()

        // Like a mouse click on the grid: launch the selected game.
        XCTAssertEqual(router.action(forPanelControl: .select, filterModeActive: false), .launchSelected)
        // Like a mouse click on a chip: activate the focused filter chip.
        XCTAssertEqual(router.action(forPanelControl: .select, filterModeActive: true), .activateFilter)
    }

    func testPanelDPadMatchesGamepadDPad() {
        let router = CabinetInputRouter()

        XCTAssertEqual(
            router.action(forPanelControl: .dPad(dx: 1, dy: 0), filterModeActive: false),
            .moveSelection(dx: 1, dy: 0)
        )
        XCTAssertEqual(
            router.action(forPanelControl: .dPad(dx: 0, dy: 1), filterModeActive: false),
            .enterFilterMode
        )
        XCTAssertEqual(
            router.action(forPanelControl: .dPad(dx: -1, dy: 0), filterModeActive: true),
            .moveFilterFocus(dx: -1, dy: 0)
        )
    }

    func testPanelScrollMapsToGridPaging() {
        let router = CabinetInputRouter()

        XCTAssertEqual(router.action(forPanelControl: .scroll(direction: 1), filterModeActive: false), .scrollGrid(dx: 1))
        XCTAssertEqual(router.action(forPanelControl: .scroll(direction: -1), filterModeActive: false), .scrollGrid(dx: -1))
    }
}
