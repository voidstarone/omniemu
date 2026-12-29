import XCTest
@testable import OmniEmu

final class FilterSidebarSelectionTests: XCTestCase {
    private func facet(_ name: FilterFacet.Name, _ ids: [String]) -> FilterFacet {
        FilterFacet(
            name: name,
            title: name.rawValue.capitalized,
            options: ids.map { FilterFacet.Option(id: $0, title: $0, count: 0) }
        )
    }

    func testEmptySelectionComposesTheUnconstrainedFilter() {
        let selection = FilterSidebarSelection()

        XCTAssertEqual(selection.filter(favoritesOnly: false, search: ""), FilterState.all)
    }

    func testFilterIncludesSearchFavoritesAndEveryFacet() {
        var selection = FilterSidebarSelection()
        selection.setChecked(true, optionID: "arcade", in: .console)
        selection.setChecked(true, optionID: "Shooter", in: .genre)
        selection.setChecked(true, optionID: ControllerKind.lightGun.rawValue, in: .controller)
        selection.setChecked(true, optionID: "two", in: .players)
        selection.setChecked(true, optionID: "1990s", in: .decade)

        let filter = selection.filter(favoritesOnly: true, search: "cop")

        XCTAssertEqual(filter.search, "cop")
        XCTAssertTrue(filter.favoritesOnly)
        XCTAssertEqual(filter.consoles, ["arcade"])
        XCTAssertEqual(filter.genres, ["Shooter"])
        XCTAssertEqual(filter.controllers, [.lightGun])
        XCTAssertEqual(filter.playerCounts, [.two])
        XCTAssertEqual(filter.decades, ["1990s"])
    }

    func testUnknownControllerIdsAreDropped() {
        var selection = FilterSidebarSelection()
        selection.setChecked(true, optionID: "not-a-controller", in: .controller)

        XCTAssertEqual(selection.filter(favoritesOnly: false, search: "").controllers, [])
    }

    func testSetCheckedTogglesOneOption() {
        var selection = FilterSidebarSelection()
        selection.setChecked(true, optionID: "ps2", in: .console)
        XCTAssertTrue(selection.isChecked("ps2", in: .console))
        XCTAssertFalse(selection.isChecked("ps2", in: .genre))

        selection.setChecked(false, optionID: "ps2", in: .console)
        XCTAssertFalse(selection.isChecked("ps2", in: .console))
    }

    func testRetainOfferedKeepsOnlyIdsStillOffered() {
        var selection = FilterSidebarSelection()
        selection.setChecked(true, optionID: "arcade", in: .console)
        selection.setChecked(true, optionID: "ps2", in: .console)
        selection.setChecked(true, optionID: "1980s", in: .decade)

        selection.retainOffered(in: [facet(.console, ["arcade", "nes"])])

        XCTAssertTrue(selection.isChecked("arcade", in: .console))
        XCTAssertFalse(selection.isChecked("ps2", in: .console))
        // A facet missing from the reload keeps its selection.
        XCTAssertTrue(selection.isChecked("1980s", in: .decade))
    }

    func testIdentifierRoundTripsIncludingOptionIdsWithSeparator() {
        let identifier = FilterSidebarSelection.identifier(facet: .genre, optionID: "Shoot|em up")
        let parsed = FilterSidebarSelection.parse(identifier: identifier)

        XCTAssertEqual(identifier, "genre|Shoot|em up")
        XCTAssertEqual(parsed?.facet, .genre)
        XCTAssertEqual(parsed?.optionID, "Shoot|em up")
    }

    func testParseRejectsMalformedIdentifiers() {
        XCTAssertNil(FilterSidebarSelection.parse(identifier: "genre"))
        XCTAssertNil(FilterSidebarSelection.parse(identifier: "nonsense|Shooter"))
        XCTAssertNil(FilterSidebarSelection.parse(identifier: ""))
    }
}
