import XCTest
@testable import OmniEmu

/// The docked-controller catalog and its filter rules: what Settings can
/// hide and how each choice restricts the library.
final class ControlChoiceTests: XCTestCase {
    private let catalog = ControlChoiceCatalog.standard

    func testStandardCatalogHasUniqueIDs() {
        let ids = catalog.choices.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids, ["lightGun", "fightStick", "gamepad", "drivingWheel", "flightStick"])
    }

    func testVisibleKeepsCatalogOrderAndIgnoresUnknownIDs() {
        let visible = catalog.visible(hiding: ["gamepad", "not-a-controller"])
        XCTAssertEqual(visible.map(\.id), ["lightGun", "fightStick", "drivingWheel", "flightStick"])
        XCTAssertEqual(catalog.visible(hiding: []).count, catalog.choices.count)
    }

    /// A catalog is open for extension: any `SelectorProp` and filter rule
    /// slot in without touching the existing types.
    func testCustomChoicesComposeIntoACatalog() {
        let custom = ControlChoice(id: "trackball", title: "Trackball", filter: ControllerKindFilter(kind: .trackball), prop: GamepadProp())
        let extended = ControlChoiceCatalog(choices: catalog.choices + [custom])
        XCTAssertEqual(extended.choice(withID: "trackball")?.title, "Trackball")
        XCTAssertEqual(extended.visible(hiding: ["trackball"]).count, catalog.choices.count)
    }

    func testFiltersReplaceEachOtherAndReportThemselves() {
        var state = FilterState.all
        let gun = LightGunFilter()
        let wheel = ControllerKindFilter(kind: .wheel)

        gun.apply(to: &state)
        XCTAssertTrue(gun.isApplied(in: state))
        XCTAssertFalse(wheel.isApplied(in: state))

        wheel.apply(to: &state)
        XCTAssertFalse(state.lightGunOnly)
        XCTAssertEqual(state.controllers, [.wheel])
        XCTAssertTrue(wheel.isApplied(in: state))

        ControlFilterState.clear(&state)
        XCTAssertTrue(ControlFilterState.isClear(state))
    }

    func testMarqueeNamesTheChoice() {
        XCTAssertEqual(catalog.choice(withID: "flightStick")?.filterMarquee, "Flight Stick games")
    }
}
