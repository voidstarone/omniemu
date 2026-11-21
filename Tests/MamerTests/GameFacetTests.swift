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
        bios: Bool = false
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
    }

    func testControllerKinds() {
        XCTAssertEqual(ControllerKind.kinds(controls: ["joy8way"], buttons: 6), [.fightPad])
        XCTAssertEqual(ControllerKind.kinds(controls: ["joy8way"], buttons: 3), [.joystick])
        XCTAssertEqual(ControllerKind.kinds(controls: ["dial", "pedal"], buttons: 2), [.wheel])
        XCTAssertEqual(ControllerKind.kinds(controls: ["lightgun"], buttons: 1), [.lightGun])
        XCTAssertEqual(ControllerKind.kinds(controls: ["trackball"], buttons: 3), [.trackball])
        XCTAssertEqual(ControllerKind.kinds(controls: ["only_buttons"], buttons: 1), [.buttons])
        XCTAssertEqual(
            ControllerKind.kinds(controls: ["stick", "lightgun"], buttons: 2),
            [.lightGun, .joystick]
        )
        XCTAssertEqual(ControllerKind.kinds(controls: [], buttons: 0), [])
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
            game(title: "Ratchet & Clank", emulator: "pcsx2", year: nil, genre: nil, controls: [], buttons: 0),
            game(title: "Neo Geo BIOS", year: "1990", genre: nil, controls: [], buttons: 0, bios: true),
        ]
        let facets = GameLibrary.facets(
            for: entries,
            consoleTitles: ["mame": "Arcade", "pcsx2": "PlayStation 2"],
            consoleOrder: ["mame", "pcsx2"]
        )

        XCTAssertEqual(facets.map(\.name), [.console, .genre, .controller, .decade])

        let console = facets[0]
        XCTAssertEqual(console.options.map(\.id), ["mame", "pcsx2"])
        XCTAssertEqual(console.options.map(\.title), ["Arcade", "PlayStation 2"])
        XCTAssertEqual(console.options.map(\.count), [3, 1], "BIOS sets are not counted")

        let genre = facets[1]
        // Equal counts fall back to alphabetical order.
        XCTAssertEqual(genre.options.map(\.id), ["Fighting", "Other", "Racing", "Shooter"])
        XCTAssertEqual(genre.options.map(\.count), [1, 1, 1, 1])

        let controller = facets[2]
        XCTAssertEqual(controller.options.map(\.id), ["fightPad", "lightGun", "wheel"])
        XCTAssertEqual(controller.options.map(\.count), [1, 1, 1])

        let decade = facets[3]
        XCTAssertEqual(decade.options.map(\.id), ["1980s", "1990s"])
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
        combined.consoles = ["mame"]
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
}
