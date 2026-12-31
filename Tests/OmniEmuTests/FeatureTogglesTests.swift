import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
final class FeatureTogglesTests: XCTestCase {
    private final class Follower {
        var states: [Bool] = []
    }

    private let other = AppFeature(id: "other", isOnByDefault: true)

    private func choices(_ feature: AppFeature, isOn: Bool) -> FeatureChoices {
        var choices = FeatureChoices()
        choices.set(feature, isOn: isOn)
        return choices
    }

    private func follow(_ feature: AppFeature, in toggles: FeatureFollowing, as follower: Follower) {
        toggles.follow(feature, as: follower) { [weak follower] in follower?.states.append($0) }
    }

    func testFeaturesStartAtTheirDefault() {
        let toggles = FeatureTogglesImpl()
        XCTAssertFalse(toggles.isOn(.cabinetMode))
        XCTAssertFalse(toggles.isOn(.lightGuns))
        XCTAssertFalse(toggles.isOn(.sinden))
        XCTAssertTrue(toggles.isOn(other))
    }

    func testFollowersHearTheStateAtOnceAndThenOnlyItsChanges() {
        let toggles = FeatureTogglesImpl()
        let cabinet = Follower(), others = Follower()
        follow(.cabinetMode, in: toggles, as: cabinet)
        follow(other, in: toggles, as: others)

        toggles.use(choices(.cabinetMode, isOn: true))
        toggles.use(choices(.cabinetMode, isOn: true))
        toggles.use(FeatureChoices())

        XCTAssertEqual(cabinet.states, [false, true, false])
        XCTAssertEqual(others.states, [true])
    }

    func testAFollowerThatIsGoneIsNotCalled() {
        let toggles = FeatureTogglesImpl()
        var calls = 0
        var follower: Follower? = Follower()
        toggles.follow(.cabinetMode, as: follower!) { _ in calls += 1 }
        follower = nil
        toggles.use(choices(.cabinetMode, isOn: true))
        XCTAssertEqual(calls, 1)
    }

    func testChoicesOfAnotherBuildAreKept() throws {
        let stored = try JSONEncoder().encode(["fromTheFuture": true])
        var choices = try JSONDecoder().decode(FeatureChoices.self, from: stored)
        choices.set(.cabinetMode, isOn: true)
        choices.set(.cabinetMode, isOn: false)
        XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: JSONEncoder().encode(choices)), ["fromTheFuture": true])
    }

    func testTheGameMenuIsThereOnlyWithLightGuns() throws {
        final class Host: MenuBarHosting {
            var mainMenu: NSMenu?
            var windowsMenu: NSMenu?
        }
        let menu = AppMainMenu(), host = Host(), none = #selector(NSObject.description)
        menu.install(actions: AppMainMenu.Actions(
            target: self, showAbout: none, checkForUpdates: none, showPreferences: none, toggleSindenMode: none,
            rescanLibrary: none, fetchMetadata: none, fetchAllMetadata: none, openDonationPage: none
        ), tvMenu: TVMenu(macView: RemotePlayer(PlayerDescription(
            title: "", usesGuns: false, isLinked: false, filters: [], filter: .pixels, volume: 1
        )) { _ in }), in: host)
        let item = try XCTUnwrap(host.mainMenu?.items.first { $0.submenu?.title == "Game" })
        XCTAssertTrue(item.isHidden)
        menu.showLightGuns(offered: true)
        XCTAssertFalse(item.isHidden)
        let sinden = try XCTUnwrap(item.submenu?.items.last)
        XCTAssertTrue(sinden.isHidden, "a feature of its own")
        menu.showSinden(offered: true)
        XCTAssertFalse(sinden.isHidden)
    }

    func testTheViewMenuOffersCabinetModeOnlyWhileItIsOn() throws {
        let menu = AppMainMenu()
        let item = try XCTUnwrap(menu.makeViewMenu().items.first { $0.action == #selector(MainWindowController.toggleCabinet(_:)) })
        XCTAssertTrue(item.isHidden)
        menu.showCabinetMode(offered: true)
        XCTAssertFalse(item.isHidden)
        menu.showCabinetMode(offered: false)
        XCTAssertTrue(item.isHidden)
    }
}
