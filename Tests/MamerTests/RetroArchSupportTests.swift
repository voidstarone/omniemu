import XCTest
@testable import mamer

final class RetroArchSupportTests: XCTestCase {
    // MARK: - ConsoleCatalog

    func testConsoleCatalogMapsLibretroNames() {
        XCTAssertEqual(
            ConsoleCatalog.console(forLibretroName: "Sony - PlayStation"),
            ConsoleCatalog.Console(key: "psx", title: "PlayStation")
        )
        XCTAssertEqual(
            ConsoleCatalog.console(forLibretroName: "Sega - Mega Drive - Genesis"),
            ConsoleCatalog.Console(key: "genesis", title: "Sega Genesis")
        )
        XCTAssertNil(ConsoleCatalog.console(forLibretroName: "Not A System"))
    }

    func testConsoleCatalogMapsMAMESoftwareLists() {
        XCTAssertEqual(
            ConsoleCatalog.console(forMAMESoftwareList: "megadriv")?.key,
            "genesis"
        )
        XCTAssertEqual(
            ConsoleCatalog.console(forMAMESoftwareList: "snes")?.key,
            "snes"
        )
        XCTAssertEqual(
            ConsoleCatalog.console(forMAMESoftwareList: "psx")?.key,
            "psx"
        )
        XCTAssertNil(ConsoleCatalog.console(forMAMESoftwareList: "c64"))
    }

    func testDirectoryNameRoundTripsConsoleKey() {
        XCTAssertEqual(ConsoleCatalog.directoryName(forConsoleKey: "ps2"), "Sony - PlayStation 2")
        XCTAssertEqual(ConsoleCatalog.directoryName(forConsoleKey: "arcade"), "MAME")
        XCTAssertNil(ConsoleCatalog.directoryName(forConsoleKey: "unknown"))
    }

    // MARK: - Playlist parsing

    private func writePlaylist(_ json: [String: Any], name: String = "Test.lpl") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-retroarch-\(UUID().uuidString)-\(name)")
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]).write(to: url)
        return url
    }

    func testParsesPlaylistItems() throws {
        let url = try writePlaylist([
            "version": "1.4",
            "items": [
                [
                    "path": "/roms/snes/Super Mario World.sfc",
                    "label": "Super Mario World",
                    "core_path": "/cores/snes9x_libretro.dylib",
                    "core_name": "Snes9x",
                    "crc32": "B19ED489",
                    "db_name": "Nintendo - Super Nintendo Entertainment System.lpl",
                ],
            ],
        ])

        let items = RetroArchProvider.parse(url)
        try? FileManager.default.removeItem(at: url)

        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].path, "/roms/snes/Super Mario World.sfc")
        XCTAssertEqual(items[0].label, "Super Mario World")
        XCTAssertEqual(items[0].corePath, "/cores/snes9x_libretro.dylib")
        XCTAssertEqual(items[0].dbName, "Nintendo - Super Nintendo Entertainment System.lpl")
    }

    func testParseSurvivesMissingFieldsAndGarbage() throws {
        let url = try writePlaylist([
            "items": [
                ["label": "Only A Label"],
                [:],
            ],
        ])

        let items = RetroArchProvider.parse(url)
        try? FileManager.default.removeItem(at: url)

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].label, "Only A Label")
        XCTAssertEqual(items[1].corePath, "")
    }

    func testParseReturnsEmptyForNonPlaylistFile() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-retroarch-\(UUID().uuidString).lpl")
        try Data(Array("just text".utf8)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(RetroArchProvider.parse(url), [])
    }

    // MARK: - Provider games

    @MainActor
    func testBuildsGamesFromPlaylistsWithConsoleSeparation() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mamer-retroarch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let psxURL = dir.appendingPathComponent("Sony - PlayStation.lpl")
        try JSONSerialization.data(withJSONObject: [
            "items": [
                [
                    "path": "/roms/psx/Final Fantasy VII.cue",
                    "label": "Final Fantasy VII",
                    "core_path": "/cores/duckstation_libretro.dylib",
                    "core_name": "DuckStation",
                ],
            ],
        ]).write(to: psxURL)
        let snesURL = dir.appendingPathComponent("Nintendo - Super Nintendo Entertainment System.lpl")
        try JSONSerialization.data(withJSONObject: [
            "items": [
                [
                    "path": "/roms/snes/Super Mario World.sfc",
                    "label": "Super Mario World",
                    "core_path": "/cores/snes9x_libretro.dylib",
                    "core_name": "Snes9x",
                ],
            ],
        ]).write(to: snesURL)

        let config = EmulatorConfig(
            id: "retroarch",
            displayName: "RetroArch",
            executable: "/Applications/RetroArch.app/Contents/MacOS/retroarch",
            mediaDirectories: [MediaDirectoryConfig(path: dir.path)]
        )
        let provider = RetroArchProvider(config: config)
        let games = try await awaitGames(from: provider)

        XCTAssertEqual(games.count, 2)
        let psx = try XCTUnwrap(games.first { $0.title == "Final Fantasy VII" })
        XCTAssertEqual(psx.consoleKey, "psx")
        XCTAssertEqual(psx.consoleTitle, "PlayStation")
        XCTAssertEqual(psx.systemKey, "retroarch:psx")
        XCTAssertEqual(psx.launchHints["core"], "/cores/duckstation_libretro.dylib")

        let snes = try XCTUnwrap(games.first { $0.title == "Super Mario World" })
        XCTAssertEqual(snes.consoleKey, "snes")
        XCTAssertNotEqual(psx.consoleKey, snes.consoleKey, "consoles separate in the filter")
    }

    @MainActor
    private func awaitGames(from provider: RetroArchProvider) async -> [GameDefinition] {
        await withCheckedContinuation { continuation in
            provider.loadGames { games in
                continuation.resume(returning: games)
            }
        }
    }
}
