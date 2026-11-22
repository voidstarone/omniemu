import XCTest
@testable import mamer

@MainActor
final class GameInfoOverridesTests: XCTestCase {
    private func tempURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-overrides-\(UUID().uuidString)")
            .appendingPathComponent("game-info.json")
        return url
    }

    func testSetPersistsAndReloads() throws {
        let url = tempURL()
        let store = GameInfoOverridesStore(fileURL: url)

        store.set(GameInfoOverrides(genre: "Racing"), for: "mame:outrun")
        store.set(GameInfoOverrides(controllerKinds: [.wheel, .lightGun]), for: "mame:tcrisis")

        let reloaded = GameInfoOverridesStore(fileURL: url)
        XCTAssertEqual(reloaded.overrides(for: "mame:outrun"), GameInfoOverrides(genre: "Racing"))
        XCTAssertEqual(
            reloaded.overrides(for: "mame:tcrisis"),
            GameInfoOverrides(controllerKinds: [.wheel, .lightGun])
        )
        XCTAssertEqual(reloaded.overrides(for: "mame:unknown"), GameInfoOverrides())
    }

    func testEmptyOverrideIsRemovedFromStoreAndFile() throws {
        let url = tempURL()
        let store = GameInfoOverridesStore(fileURL: url)

        store.set(GameInfoOverrides(genre: "Racing"), for: "mame:outrun")
        store.set(GameInfoOverrides(), for: "mame:outrun")

        XCTAssertTrue(store.overrides(for: "mame:outrun").isEmpty)
        let reloaded = GameInfoOverridesStore(fileURL: url)
        XCTAssertTrue(reloaded.overrides(for: "mame:outrun").isEmpty)
    }

    func testObserverNotifiedOnSet() {
        let store = GameInfoOverridesStore(fileURL: tempURL())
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
}
