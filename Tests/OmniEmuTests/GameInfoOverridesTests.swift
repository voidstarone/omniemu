import XCTest
@testable import OmniEmu

@MainActor
final class GameInfoOverridesTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private func tempURL() -> URL {
        let url = fs.temporaryDirectory
            .appendingPathComponent("omniemu-overrides-\(UUID().uuidString)")
            .appendingPathComponent("game-info.json")
        return url
    }

    func testSetPersistsAndReloads() throws {
        let url = tempURL()
        let store = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)

        store.set(GameInfoOverrides(genre: "Racing"), for: "mame:outrun")
        store.set(GameInfoOverrides(controllerKinds: [.wheel, .lightGun]), for: "mame:tcrisis")

        let reloaded = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)
        XCTAssertEqual(reloaded.overrides(for: "mame:outrun"), GameInfoOverrides(genre: "Racing"))
        XCTAssertEqual(
            reloaded.overrides(for: "mame:tcrisis"),
            GameInfoOverrides(controllerKinds: [.wheel, .lightGun])
        )
        XCTAssertEqual(reloaded.overrides(for: "mame:unknown"), GameInfoOverrides())
    }

    func testEmptyOverrideIsRemovedFromStoreAndFile() throws {
        let url = tempURL()
        let store = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)

        store.set(GameInfoOverrides(genre: "Racing"), for: "mame:outrun")
        store.set(GameInfoOverrides(), for: "mame:outrun")

        XCTAssertTrue(store.overrides(for: "mame:outrun").isEmpty)
        let reloaded = GameInfoOverridesStore(paths: .fixture, fileURL: url, fs: fs)
        XCTAssertTrue(reloaded.overrides(for: "mame:outrun").isEmpty)
    }

    func testObserverNotifiedOnSet() {
        let store = GameInfoOverridesStore(paths: .fixture, fileURL: tempURL(), fs: fs)
        var notified = 0
        let token = store.addObserver { notified += 1 }

        store.set(GameInfoOverrides(year: "1999"), for: "mame:outrun")
        XCTAssertEqual(notified, 1)

        store.removeObserver(token)
        store.set(GameInfoOverrides(), for: "mame:outrun")
        XCTAssertEqual(notified, 1)
    }

    func testApplyingOverrides() {
        let game = GameDefinition(
            shortName: "outrun",
            title: "OutRun",
            year: "1986",
            publisher: nil,
            systemKey: "mame:sys",
            systemTitle: "System",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/roms/outrun.zip"),
            consoleKey: "arcade",
            consoleTitle: "Arcade",
            isLightGun: false,
            genre: "Driving / Race",
            controls: ["dial", "pedal"],
            buttons: 2
        )

        // No overrides: unchanged.
        XCTAssertEqual(game.applying(GameInfoOverrides()), game)

        // Field overrides replace metadata values.
        var overridden = game.applying(GameInfoOverrides(year: "1999", genre: "Racing"))
        XCTAssertEqual(overridden.year, "1999")
        XCTAssertEqual(overridden.genre, "Racing")
        XCTAssertEqual(overridden.genreBucket, "Racing")
        XCTAssertEqual(overridden.decade, "1990s")
        XCTAssertEqual(overridden.controllerKinds, [.wheel], "untouched fields keep metadata")

        // Controller kinds replace detected controls.
        overridden = game.applying(GameInfoOverrides(controllerKinds: [.fightPad]))
        XCTAssertEqual(overridden.controls, ["joy8way"])
        XCTAssertEqual(overridden.buttons, 6, "fight pad forces six buttons")
        XCTAssertEqual(overridden.controllerKinds, [.fightPad])

        // Light gun override drives the launch flag and clears it otherwise.
        overridden = game.applying(GameInfoOverrides(controllerKinds: [.lightGun]))
        XCTAssertTrue(overridden.isLightGun)
        XCTAssertTrue(overridden.controllerKinds.contains(.lightGun))

        let gunGame = game.applying(GameInfoOverrides(controllerKinds: [.joystick]))
        XCTAssertFalse(gunGame.isLightGun, "manual controllers replace the lightgun flag")

        // Empty manual set means the game declares no controllers.
        let none = game.applying(GameInfoOverrides(controllerKinds: []))
        XCTAssertEqual(none.controls, [])
        XCTAssertTrue(none.controllerKinds.isEmpty)
    }

    // MARK: - Controller override is authoritative

    private func game(
        consoleKey: String = "arcade",
        genre: String? = nil,
        controls: [String] = [],
        buttons: Int = 0
    ) -> GameDefinition {
        GameDefinition(
            shortName: "sf2",
            title: "Street Fighter II",
            year: "1991",
            publisher: nil,
            systemKey: "mame:cps1",
            systemTitle: "CPS-1",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/roms/sf2.zip"),
            consoleKey: consoleKey,
            consoleTitle: consoleKey,
            genre: genre,
            controls: controls,
            buttons: buttons
        )
    }

    /// Regression: the override was stored as raw control strings and
    /// re-derived, so {joystick} on a six-button game came back as fightPad.
    func testJoystickOverrideOnSixButtonGameStaysJoystick() {
        let sixButton = game(controls: ["joy8way"], buttons: 6)
        XCTAssertEqual(sixButton.controllerKinds, [.fightPad], "precondition: detected as a fight pad")

        let overridden = sixButton.applying(GameInfoOverrides(controllerKinds: [.joystick]))

        XCTAssertEqual(overridden.controllerKinds, [.joystick])
    }

    /// Regression: fightPad and joystick share the raw type "joy8way", so
    /// choosing both lost one of them.
    func testFightPadAndJoystickOverrideKeepsBoth() {
        let overridden = game(controls: ["dial"], buttons: 2)
            .applying(GameInfoOverrides(controllerKinds: [.fightPad, .joystick]))

        XCTAssertEqual(overridden.controllerKinds, [.fightPad, .joystick])
    }

    /// Regression: the console default (gamepad) and the Fighting genre
    /// default (fightPad) were added back on top of the override, so the
    /// user could never remove them.
    func testOverrideRemovesConsoleGamepadAndGenreFightPadDefaults() {
        let consoleGame = game(consoleKey: "ps2")
        XCTAssertEqual(consoleGame.controllerKinds, [.gamepad], "precondition: console default")
        XCTAssertEqual(
            consoleGame.applying(GameInfoOverrides(controllerKinds: [.lightGun])).controllerKinds,
            [.lightGun]
        )

        let fighter = game(genre: "Fighter / Versus", controls: ["joy8way"], buttons: 3)
        XCTAssertTrue(fighter.controllerKinds.contains(.fightPad), "precondition: genre default")
        XCTAssertEqual(
            fighter.applying(GameInfoOverrides(controllerKinds: [.joystick])).controllerKinds,
            [.joystick]
        )
        XCTAssertTrue(
            consoleGame.applying(GameInfoOverrides(controllerKinds: [])).controllerKinds.isEmpty,
            "an explicit empty set means no controllers, defaults included"
        )
    }

    func testOtherOverridesLeaveDetectedControllersAlone() {
        let fighter = game(genre: "Fighter / Versus", controls: ["joy8way"], buttons: 6)

        let overridden = fighter.applying(GameInfoOverrides(year: "1992"))

        XCTAssertNil(overridden.controllerKindsOverride)
        XCTAssertEqual(overridden.controllerKinds, fighter.controllerKinds)
    }

    func testControllerOverrideSurvivesCodableRoundTrip() throws {
        let overridden = game(consoleKey: "ps2")
            .applying(GameInfoOverrides(controllerKinds: [.fightPad, .joystick]))

        let decoded = try JSONDecoder().decode(GameDefinition.self, from: JSONEncoder().encode(overridden))

        XCTAssertEqual(decoded.controllerKindsOverride, [.fightPad, .joystick])
        XCTAssertEqual(decoded.controllerKinds, [.fightPad, .joystick])
    }
}
