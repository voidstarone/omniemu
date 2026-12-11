import XCTest
@testable import mamer

final class GameFacetTests: XCTestCase {
    private func game(
        title: String = "Street Fighter II",
        emulator: String = "mame",
        year: String? = "1984",
        genre: String? = "Fighter / Versus",
        controls: [String] = ["joy8way"],
        buttons: Int = 6,
        bios: Bool = false,
        isLightGun: Bool = false,
        consoleKey: String? = nil,
        consoleTitle: String? = nil
    ) -> GameDefinition {
        GameDefinition(
            shortName: title.lowercased().replacingOccurrences(of: " ", with: ""),
            title: title,
            year: year,
            publisher: nil,
            systemKey: "\(emulator):sys",
            systemTitle: "System",
            emulatorID: emulator,
            mediaURL: URL(fileURLWithPath: "/roms/\(title).zip"),
            consoleKey: consoleKey ?? (emulator == "mame" ? "arcade" : emulator),
            consoleTitle: consoleTitle ?? (emulator == "mame" ? "Arcade" : emulator.uppercased()),
            isLightGun: isLightGun,
            isBios: bios,
            genre: genre,
            controls: controls,
            buttons: buttons
        )
    }

    func testGenreBuckets() {
        XCTAssertEqual(GameGenre.bucket(for: "Fighter / Versus"), "Fighting")
        XCTAssertEqual(GameGenre.bucket(for: "Shooter / Gun"), "Shooter")
        XCTAssertEqual(GameGenre.bucket(for: "Driving / Race"), "Racing")
        XCTAssertEqual(GameGenre.bucket(for: "Beat 'em up / Brawler"), "Beat 'em Up")
        XCTAssertEqual(GameGenre.bucket(for: "Maze / Shooter Small"), "Maze")
        XCTAssertEqual(GameGenre.bucket(for: "Totally Made Up / Whatever"), "Other")
        XCTAssertEqual(GameGenre.bucket(for: nil), "Other")
        // libretro RDB and DuckStation GameDB style genres.
        XCTAssertEqual(GameGenre.bucket(for: "Action - Fighting"), "Fighting")
        XCTAssertEqual(GameGenre.bucket(for: "Action"), "Action")
        XCTAssertEqual(GameGenre.bucket(for: "Action - Puzzle"), "Puzzle")
        XCTAssertEqual(GameGenre.bucket(for: "Role-Playing"), "RPG")
        XCTAssertEqual(GameGenre.bucket(for: "Simulation"), "Strategy")
        XCTAssertEqual(GameGenre.bucket(for: "Shoot'em up"), "Shooter")
        XCTAssertEqual(GameGenre.bucket(for: ""), "Other")
    }

    func testControllerKinds() {
        XCTAssertEqual(ControllerKind.kinds(controls: ["joy8way"], buttons: 6), [.fightPad])
        XCTAssertEqual(ControllerKind.kinds(controls: ["joy8way"], buttons: 3), [.joystick])
        XCTAssertEqual(ControllerKind.kinds(controls: ["dial", "pedal"], buttons: 2), [.wheel])
        // MAME's analog "stick" (no ways) is a flight stick, whatever the
        // button count; digital sticks arrive folded into "joyNway".
        XCTAssertEqual(ControllerKind.kinds(controls: ["stick"], buttons: 6), [.flightStick])
        XCTAssertEqual(ControllerKind.kinds(controls: ["stick", "pedal"], buttons: 2), [.flightStick, .wheel])
        XCTAssertEqual(ControllerKind.kinds(controls: ["lightgun"], buttons: 1), [.lightGun])
        XCTAssertEqual(ControllerKind.kinds(controls: ["trackball"], buttons: 3), [.trackball])
        XCTAssertEqual(ControllerKind.kinds(controls: ["only_buttons"], buttons: 1), [.buttons])
        XCTAssertEqual(
            ControllerKind.kinds(controls: ["joy8way", "lightgun"], buttons: 2),
            [.lightGun, .joystick]
        )
        XCTAssertEqual(ControllerKind.kinds(controls: [], buttons: 0), [])
        XCTAssertEqual(ControllerKind.kinds(controls: ["gamepad"], buttons: 0), [.gamepad])
    }

    func testLightGunFlagFeedsControllerKinds() {
        // Console games have no raw controls; the curated light-gun catalog
        // flag must still surface the Light Gun controller bucket, and the
        // console default adds the Gamepad bucket.
        let gun = game(emulator: "pcsx2", genre: nil, controls: [], buttons: 0, isLightGun: true)
        XCTAssertEqual(gun.controllerKinds, [.lightGun, .gamepad])

        let pad = game(emulator: "pcsx2", genre: nil, controls: [], buttons: 0)
        XCTAssertEqual(pad.controllerKinds, [.gamepad])

        // Arcade games keep their metadata-derived buckets only.
        let fighter = game(emulator: "mame", controls: ["joy8way"], buttons: 6, consoleKey: "arcade")
        XCTAssertEqual(fighter.controllerKinds, [.fightPad])
    }

    func testFightingGenreEarnsFightStick() {
        // Four-button fighters (Neo Geo) miss the six-button heuristic;
        // the genre still awards the fight stick.
        let neoGeoFighter = game(genre: "Fighter / Versus", controls: ["joy8way"], buttons: 4, consoleKey: "arcade")
        XCTAssertEqual(neoGeoFighter.controllerKinds, [.fightPad, .joystick])

        // Console fighters with genre metadata join too, keeping the
        // platform-default gamepad bucket.
        let consoleFighter = game(emulator: "pcsx2", genre: "Action - Fighting", controls: [], buttons: 0)
        XCTAssertEqual(consoleFighter.controllerKinds, [.fightPad, .gamepad])

        // Non-fighting joystick games stay plain joysticks.
        let platformer = game(genre: "Platform / Runner", controls: ["joy8way"], buttons: 2, consoleKey: "arcade")
        XCTAssertEqual(platformer.controllerKinds, [.joystick])
    }

    func testDecade() {
        XCTAssertEqual(game(year: "1984").decade, "1980s")
        XCTAssertEqual(game(year: "2001").decade, "2000s")
        XCTAssertEqual(game(year: "197?").decade, "1970s")
        XCTAssertNil(game(year: nil).decade)
        XCTAssertNil(game(year: "??").decade)
    }

    func testFacetsGroupAndCount() {
        let entries = [
            game(title: "Street Fighter II", year: "1991", genre: "Fighter / Versus", controls: ["joy8way"], buttons: 6),
            game(title: "Time Crisis", year: "1996", genre: "Shooter / Gun", controls: ["lightgun"], buttons: 1),
            game(title: "OutRun", year: "1986", genre: "Driving / Race", controls: ["dial", "pedal"], buttons: 2),
            game(title: "Ratchet & Clank", emulator: "pcsx2", year: nil, genre: nil, controls: [], buttons: 0, consoleKey: "ps2", consoleTitle: "PlayStation 2"),
            game(title: "Neo Geo BIOS", year: "1990", genre: nil, controls: [], buttons: 0, bios: true),
        ]
        let facets = GameLibrary.facets(for: entries)

        XCTAssertEqual(facets.map(\.name), [.console, .genre, .controller, .decade])

        let console = facets[0]
        XCTAssertEqual(console.options.map(\.id), ["arcade", "ps2"])
        XCTAssertEqual(console.options.map(\.title), ["Arcade", "PlayStation 2"])
        XCTAssertEqual(console.options.map(\.count), [3, 1], "BIOS sets are not counted")

        let genre = facets[1]
        // Equal counts fall back to alphabetical order.
        XCTAssertEqual(genre.options.map(\.id), ["Fighting", "Other", "Racing", "Shooter"])
        XCTAssertEqual(genre.options.map(\.count), [1, 1, 1, 1])

        let controller = facets[2]
        // Declaration order leads with the cabinet selector buckets.
        XCTAssertEqual(controller.options.map(\.id), ["lightGun", "fightPad", "gamepad", "wheel"])
        XCTAssertEqual(controller.options.map(\.count), [1, 1, 1, 1])

        let decade = facets[3]
        XCTAssertEqual(decade.options.map(\.id), ["1980s", "1990s"])
    }

    func testLightGunFlagCountsInControllerFacet() {
        let entries = [
            game(title: "Time Crisis II", emulator: "pcsx2", year: nil, genre: nil, controls: [], buttons: 0, isLightGun: true),
            game(title: "Street Fighter II", genre: "Fighter / Versus"),
        ]
        let facets = GameLibrary.facets(for: entries)
        let controller = facets.first { $0.name == .controller }
        XCTAssertEqual(controller?.options.map(\.id), ["lightGun", "fightPad", "gamepad"])
        XCTAssertEqual(controller?.options.map(\.count), [1, 1, 1])
    }

    func testFacetFilteringCombines() {
        let entries = [
            game(title: "Street Fighter II", year: "1991", genre: "Fighter / Versus", controls: ["joy8way"], buttons: 6),
            game(title: "Time Crisis", year: "1996", genre: "Shooter / Gun", controls: ["lightgun"], buttons: 1),
            game(title: "OutRun", year: "1986", genre: "Driving / Race", controls: ["dial"], buttons: 2),
            game(title: "Ratchet & Clank", emulator: "pcsx2", year: nil, genre: nil, controls: [], buttons: 0),
        ]

        var genreFilter = FilterState()
        genreFilter.genres = ["Fighting"]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: genreFilter).map(\.title), ["Street Fighter II"])

        var controllerFilter = FilterState()
        controllerFilter.controllers = [.wheel]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: controllerFilter).map(\.title), ["OutRun"])

        controllerFilter.controllers = [.gamepad]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: controllerFilter).map(\.title), ["Ratchet & Clank"])

        var decadeFilter = FilterState()
        decadeFilter.decades = ["1990s"]
        XCTAssertEqual(
            GameLibrary.filtered(entries: entries, filter: decadeFilter).map(\.title),
            ["Street Fighter II", "Time Crisis"]
        )

        var consoleFilter = FilterState()
        consoleFilter.consoles = ["pcsx2"]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: consoleFilter).map(\.title), ["Ratchet & Clank"])

        var combined = FilterState()
        combined.consoles = ["arcade"]
        combined.decades = ["1980s"]
        combined.controllers = [.fightPad]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: combined).map(\.title), [], "facets AND together")
        combined.controllers = [.wheel]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: combined).map(\.title), ["OutRun"])
    }

    func testBiosHiddenByDefault() {
        let entries = [
            game(title: "Neo Geo BIOS", bios: true),
            game(title: "Metal Slug"),
        ]
        XCTAssertEqual(GameLibrary.filtered(entries: entries, filter: .all).map(\.title), ["Metal Slug"])
    }

    func testConsolesMergeAcrossBackends() {
        let entries = [
            game(title: "Final Fantasy VII", emulator: "duckstation", consoleKey: "psx", consoleTitle: "PlayStation"),
            game(title: "Metal Gear Solid", emulator: "retroarch", consoleKey: "psx", consoleTitle: "PlayStation"),
            game(title: "Time Crisis 3", emulator: "pcsx2", consoleKey: "ps2", consoleTitle: "PlayStation 2"),
        ]
        let facets = GameLibrary.facets(for: entries)
        let console = facets[0]
        XCTAssertEqual(console.options.map(\.id), ["psx", "ps2"], "one console per platform, not per backend")
        XCTAssertEqual(console.options.map(\.count), [2, 1])

        var filter = FilterState()
        filter.consoles = ["psx"]
        XCTAssertEqual(
            GameLibrary.filtered(entries: entries, filter: filter).map(\.title),
            ["Final Fantasy VII", "Metal Gear Solid"]
        )
    }

    func testConfiguredConsolesAppearWithZeroCount() {
        let entries = [
            game(title: "Time Crisis 3", emulator: "pcsx2", consoleKey: "ps2", consoleTitle: "PlayStation 2"),
        ]
        let configured: [ConsoleCatalog.Console] = [
            ConsoleCatalog.Console(key: "ps2", title: "PlayStation 2"),
            ConsoleCatalog.Console(key: "ps3", title: "PlayStation 3"),
            ConsoleCatalog.Console(key: "arcade", title: "Arcade"),
        ]
        let facets = GameLibrary.facets(for: entries, configuredConsoles: configured)
        let console = facets[0]
        XCTAssertEqual(console.options.map(\.id), ["ps2", "ps3", "arcade"], "scanned consoles first, then configured")
        XCTAssertEqual(console.options.map(\.count), [1, 0, 0])
        XCTAssertEqual(console.options.map(\.title), ["PlayStation 2", "PlayStation 3", "Arcade"])
    }

    func testConfiguredConsolesDontDuplicateScanned() {
        let entries = [
            game(title: "Street Fighter II", emulator: "mame", consoleKey: "arcade", consoleTitle: "Arcade"),
        ]
        let configured = [ConsoleCatalog.Console(key: "arcade", title: "Arcade")]
        let facets = GameLibrary.facets(for: entries, configuredConsoles: configured)
        XCTAssertEqual(facets[0].options.map(\.id), ["arcade"])
        XCTAssertEqual(facets[0].options.map(\.count), [1])
    }

    func testConfiguredConsolesForEmulator() {
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "pcsx2", softwareListMachines: [], hasArcadeDirectories: false)
                .map(\.key),
            ["ps2"]
        )
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "duckstation", softwareListMachines: [], hasArcadeDirectories: false)
                .map(\.key),
            ["psx"]
        )
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "rpcs3", softwareListMachines: [], hasArcadeDirectories: false)
                .map(\.key),
            ["ps3"]
        )
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "mame", softwareListMachines: ["megadriv", "c64"], hasArcadeDirectories: true)
                .map(\.key),
            ["arcade", "genesis", "c64"],
            "arcade only when an ungrouped rom directory exists; known softlists map to catalog consoles"
        )
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "mame", softwareListMachines: ["megadriv"], hasArcadeDirectories: false)
                .map(\.key),
            ["genesis"]
        )
        XCTAssertEqual(
            ConsoleCatalog.configuredConsoles(emulatorID: "retroarch", softwareListMachines: [], hasArcadeDirectories: false),
            [],
            "retroarch consoles come from playlists at scan time"
        )
    }
}
