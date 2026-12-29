import XCTest
@testable import OmniEmu

final class CabinetFilterOptionTests: XCTestCase {
    private func model() -> CabinetFilterViewModel {
        func facet(_ name: FilterFacet.Name, _ ids: [String]) -> FilterFacet {
            FilterFacet(name: name, title: name.rawValue, options: ids.map { FilterFacet.Option(id: $0, title: $0, count: 0) })
        }
        return CabinetFilterViewModel(facets: [
            facet(.console, ["mame"]),
            facet(.genre, ["Fighting"]),
            facet(.controller, ["lightGun", "wheel"]),
            facet(.players, ["two"]),
            facet(.decade, ["1980s"]),
        ])
    }

    private func isActive(_ model: CabinetFilterViewModel, _ id: String) -> Bool {
        model.rows[1].first { $0.action == .toggle(facet: model.selectedCategory!, id: id) }?.isActive ?? false
    }

    func testEveryFacetTogglesOnAndOffAndMirrorsIntoState() {
        var model = model()
        let cases: [(FilterFacet.Name, String)] = [
            (.console, "mame"), (.genre, "Fighting"), (.controller, "wheel"), (.players, "two"), (.decade, "1980s"),
        ]
        for (facet, id) in cases {
            model.apply(.selectCategory(facet: facet))
            XCTAssertFalse(isActive(model, id))
            model.apply(.toggle(facet: facet, id: id))
            XCTAssertTrue(isActive(model, id), "\(facet) on")
            model.apply(.toggle(facet: facet, id: id))
            XCTAssertFalse(isActive(model, id), "\(facet) off")
        }
        XCTAssertEqual(model.state, FilterState.all)
    }

    func testTogglesLandInTheMatchingStateSet() {
        var model = model()
        model.apply(.toggle(facet: .console, id: "mame"))
        model.apply(.toggle(facet: .genre, id: "Fighting"))
        model.apply(.toggle(facet: .controller, id: "wheel"))
        model.apply(.toggle(facet: .decade, id: "1980s"))
        XCTAssertEqual(model.state.consoles, ["mame"])
        XCTAssertEqual(model.state.genres, ["Fighting"])
        XCTAssertEqual(model.state.controllers, [.wheel])
        XCTAssertEqual(model.state.decades, ["1980s"])
    }

    func testUnknownControllerIdIsIgnored() {
        var model = model()
        model.apply(.toggle(facet: .controller, id: "not-a-controller"))
        XCTAssertEqual(model.state.controllers, [])
    }
}
