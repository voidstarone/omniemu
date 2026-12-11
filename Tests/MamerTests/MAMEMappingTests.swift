import XCTest
@testable import mamer

final class MAMEMappingTests: XCTestCase {
    func testResolvePrefersGameOverrideOverSystem() {
        let system = MAMEMappingConfig()
        var game = MAMEGameMapping()
        game.lightGun = MAMEDeviceAssignment(player1Index: 7, player2Index: 8)

        let resolved = MAMEMappingResolver.resolve(system: system, game: game, kind: .lightGun)
        XCTAssertEqual(resolved, game.lightGun)

        // A kind the game does not override falls back to the system row.
        XCTAssertEqual(
            MAMEMappingResolver.resolve(system: system, game: game, kind: .fightPad),
            system.fightPad
        )
        // Kinds outside the mapping system resolve to nothing.
        XCTAssertNil(MAMEMappingResolver.resolve(system: system, game: game, kind: .wheel))
    }

    func testAppliesToMappedKindsAndOverrides() {
        let arcadeFighter = makeGame(controls: ["joy8way"], buttons: 6)
        XCTAssertTrue(MAMEMappingResolver.applies(to: arcadeFighter, override: nil))

        // An override applies even when the game's own kinds do not map.
        let dialGame = makeGame(controls: ["dial"], buttons: 2)
        XCTAssertFalse(MAMEMappingResolver.applies(to: dialGame, override: nil))
        var override = MAMEGameMapping()
        override.fightPad = MAMEDeviceAssignment(player1Index: 1, player2Index: 2)
        XCTAssertTrue(MAMEMappingResolver.applies(to: dialGame, override: override))
        XCTAssertFalse(MAMEMappingResolver.applies(to: dialGame, override: MAMEGameMapping()))
    }

    func testMappedKindsAreDerivedFromBothKeyedStores() {
        XCTAssertEqual(MAMEMappingResolver.mappedKinds, [.lightGun, .fightPad, .gamepad])
        XCTAssertEqual(Set(MAMEMappingConfig.slots.keys), Set(MAMEGameMapping.slots.keys))
        var game = MAMEGameMapping()
        let assignment = MAMEDeviceAssignment(player1Index: 3, player2Index: 4)
        for kind in ControllerKind.allCases {
            game.set(assignment, for: kind)
            XCTAssertEqual(game.assignment(for: kind), MAMEMappingResolver.mappedKinds.contains(kind) ? assignment : nil)
        }
        XCTAssertFalse(game.isEmpty)
        for kind in MAMEMappingResolver.mappedKinds { game.set(nil, for: kind) }
        XCTAssertTrue(game.isEmpty)
    }

    func testMinimumIndexPerKind() {
        XCTAssertEqual(MAMEMappingResolver.minimumIndex(for: .lightGun), 1)
        XCTAssertEqual(MAMEMappingResolver.minimumIndex(for: .fightPad), 1)
        XCTAssertEqual(MAMEMappingResolver.minimumIndex(for: .gamepad), 1)
    }

    private func makeGame(controls: [String], buttons: Int) -> GameDefinition {
        GameDefinition(
            shortName: "test",
            title: "Test",
            year: nil,
            publisher: nil,
            systemKey: "mame:arcade",
            systemTitle: "Arcade",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/tmp/test.zip"),
            consoleKey: "arcade",
            controls: controls,
            buttons: buttons
        )
    }
}

@MainActor
final class MAMEGameMappingStoreTests: XCTestCase {
    private func makeStore() throws -> (store: MAMEGameMappingStore, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = MAMEGameMappingStore(paths: AppPaths(
            supportDirectory: directory,
            cacheDirectory: directory
        ))
        return (store, directory)
    }

    func testSetAndReloadRoundTrip() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 5, player2Index: 6)
        store.set(hotd, for: "hotd")
        XCTAssertEqual(store.mapping(for: "hotd"), hotd)
        XCTAssertTrue(store.snapshot()["hotd"] != nil)

        // A fresh store on the same directory reloads the file.
        let reloaded = MAMEGameMappingStore(paths: AppPaths(
            supportDirectory: directory,
            cacheDirectory: directory
        ))
        XCTAssertEqual(reloaded.mapping(for: "hotd"), hotd)
    }

    func testClearingLastKindRemovesEntry() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var hotd = MAMEGameMapping()
        hotd.lightGun = MAMEDeviceAssignment(player1Index: 5, player2Index: 6)
        store.set(hotd, for: "hotd")

        hotd.set(nil, for: .lightGun)
        store.set(hotd, for: "hotd")

        XCTAssertNil(store.mapping(for: "hotd"))
        XCTAssertTrue(store.snapshot().isEmpty)
    }

    func testObserverFiresOnSet() throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        var notified = 0
        _ = store.addObserver { notified += 1 }

        var mapping = MAMEGameMapping()
        mapping.gamepad = MAMEDeviceAssignment(player1Index: 1, player2Index: 2)
        store.set(mapping, for: "sf2")
        XCTAssertEqual(notified, 1)
    }
}
