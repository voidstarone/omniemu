import XCTest
@testable import OmniEmu

final class CabinetFilterViewModelTests: XCTestCase {
    private func facet(_ name: FilterFacet.Name, _ options: [(id: String, title: String)]) -> FilterFacet {
        FilterFacet(
            name: name,
            title: name.rawValue.capitalized,
            options: options.map { FilterFacet.Option(id: $0.id, title: $0.title, count: 0) }
        )
    }

    private func facets() -> [FilterFacet] {
        [
            facet(.console, [("mame", "Arcade"), ("pcsx2", "PlayStation 2")]),
            facet(.genre, [("Fighting", "Fighting"), ("Shooter", "Shooter")]),
            facet(.controller, [("lightGun", "Light Gun"), ("wheel", "Wheel")]),
            facet(.decade, [("1980s", "1980s"), ("1990s", "1990s")]),
        ]
    }

    func testAConsoleNoLongerOfferedStopsFiltering() {
        let console = facets().first { $0.name == .console }?.options.first?.id ?? ""
        let state = FilterState(consoles: [console, "hidden"])
        XCTAssertEqual(CabinetFilterViewModel(facets: facets(), state: state).state.consoles, [console])
    }

    func testTopRowShowsFavoritesAndCategoryButtons() {
        let model = CabinetFilterViewModel(facets: facets())

        XCTAssertEqual(model.rows.count, 2)
        XCTAssertEqual(model.rows[0].map(\.title), ["★ Favorites", "Console", "Genre", "Controller", "Decade"])
        XCTAssertEqual(model.rows[0][0].action, .toggleFavorites)
        XCTAssertEqual(model.rows[0][1].action, .selectCategory(facet: .console))
        XCTAssertEqual(model.rows[0][4].action, .selectCategory(facet: .decade))
    }

    func testChipRowDefaultsToFirstFacet() {
        let model = CabinetFilterViewModel(facets: facets())

        XCTAssertEqual(model.selectedCategory, .console)
        XCTAssertTrue(model.rows[0][1].isActive)
        XCTAssertEqual(model.rows[1].map(\.title), ["Arcade", "PlayStation 2"])
        XCTAssertEqual(model.rows[1][0].action, .toggle(facet: .console, id: "mame"))
    }

    func testSelectCategorySwitchesChipRow() {
        var model = CabinetFilterViewModel(facets: facets())

        model.apply(.selectCategory(facet: .genre))
        XCTAssertEqual(model.selectedCategory, .genre)
        XCTAssertEqual(model.rows[1].map(\.title), ["Fighting", "Shooter"])
        XCTAssertTrue(model.rows[0][2].isActive, "selected category button highlights")
        XCTAssertFalse(model.rows[0][1].isActive)

        model.apply(.selectCategory(facet: .decade))
        XCTAssertEqual(model.rows[1].map(\.title), ["1980s", "1990s"])
    }

    func testEmptyFacetsProduceEmptyChipRow() {
        let model = CabinetFilterViewModel(facets: [
            facet(.console, []),
            facet(.genre, [("Fighting", "Fighting")]),
            facet(.controller, []),
            facet(.decade, []),
        ])

        XCTAssertEqual(model.rows[0].map(\.title), ["★ Favorites", "Genre"])
        XCTAssertEqual(model.selectedCategory, .genre)
        XCTAssertEqual(model.rows[1].map(\.title), ["Fighting"])
    }

    func testSelectedCategoryFallsBackWhenFacetDisappears() {
        // Simulates a reload after the library loses the selected facet.
        let state = CabinetFilterViewModel(facets: facets(), state: .all, selectedCategory: .decade).state
        let model = CabinetFilterViewModel(
            facets: [facet(.console, [("mame", "Arcade")])],
            state: state,
            selectedCategory: .decade
        )

        XCTAssertEqual(model.selectedCategory, .console)
    }

    func testFacetToggleUpdatesStateAndHighlights() {
        var model = CabinetFilterViewModel(facets: facets())

        model.apply(.toggle(facet: .console, id: "mame"))
        XCTAssertEqual(model.state.consoles, ["mame"])
        XCTAssertTrue(model.rows[1][0].isActive)

        model.apply(.toggle(facet: .controller, id: "wheel"))
        XCTAssertEqual(model.state.controllers, [.wheel])
        XCTAssertEqual(model.state.consoles, ["mame"], "facet selections combine")

        model.apply(.toggle(facet: .console, id: "mame"))
        XCTAssertTrue(model.state.consoles.isEmpty)
        XCTAssertFalse(model.rows[1][0].isActive)
        XCTAssertEqual(model.state.controllers, [.wheel], "other facets keep their selection")
        XCTAssertEqual(model.state.search, "")

        // A toggled option highlights once its category is selected.
        model.apply(.selectCategory(facet: .controller))
        XCTAssertTrue(model.rows[1].first { $0.action == .toggle(facet: .controller, id: "wheel") }?.isActive == true)
    }

    func testUnknownControllerIdIsIgnored() {
        var model = CabinetFilterViewModel(facets: facets())
        model.apply(.toggle(facet: .controller, id: "notakind"))
        XCTAssertTrue(model.state.controllers.isEmpty)
    }

    func testFavoritesToggleKeepsFacetSelections() {
        var model = CabinetFilterViewModel(facets: facets())
        model.apply(.toggle(facet: .genre, id: "Shooter"))
        model.apply(.toggleFavorites)

        XCTAssertTrue(model.state.favoritesOnly)
        XCTAssertEqual(model.state.genres, ["Shooter"])
        XCTAssertTrue(model.rows[0][0].isActive)

        // Genre chips show the selection once the genre category is selected.
        model.apply(.selectCategory(facet: .genre))
        XCTAssertTrue(model.rows[1].first { $0.action == .toggle(facet: .genre, id: "Shooter") }?.isActive == true)
    }

    func testControlChoicesAreExclusive() {
        var model = CabinetFilterViewModel(facets: facets())
        let catalog = ControlChoiceCatalog.standard
        func choice(_ id: String) -> ControlChoice { catalog.choice(withID: id)! }

        model.setControlChoice(choice("fightStick"))
        XCTAssertFalse(model.state.lightGunOnly)
        XCTAssertEqual(model.state.controllers, [.fightPad])

        // Switching choices replaces the previous restriction.
        model.setControlChoice(choice("gamepad"))
        XCTAssertEqual(model.state.controllers, [.gamepad])

        model.setControlChoice(choice("drivingWheel"))
        XCTAssertEqual(model.state.controllers, [.wheel])

        model.setControlChoice(choice("flightStick"))
        XCTAssertEqual(model.state.controllers, [.flightStick])

        // Light gun uses the dedicated flag and clears controller kinds.
        model.setControlChoice(choice("lightGun"))
        XCTAssertTrue(model.state.lightGunOnly)
        XCTAssertTrue(model.state.controllers.isEmpty)

        // Nil clears everything.
        model.setControlChoice(nil)
        XCTAssertFalse(model.state.lightGunOnly)
        XCTAssertTrue(model.state.controllers.isEmpty)
    }
}
