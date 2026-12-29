import XCTest
@testable import OmniEmu

/// Moving emulators' folders to platforms, and keeping config.plist
/// readable by versions of OmniEmu that do not know platforms.
final class PlatformConfigTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    /// How config.plist looked before platforms.
    private let legacy: [String: Any] = [
        "emulators": [
            ["id": "duckstation", "displayName": "DuckStation", "executable": "/d", "mediaDirectories": [["path": "/ps1"]]],
            ["id": "mame", "displayName": "MAME", "executable": "/m",
             "mediaDirectories": [["path": "/sets"], ["path": "/md", "group": "megadriv"], ["path": "/c64", "group": "c64"]],
             "artworkDirectories": ["/snap"]],
            ["id": "retroarch", "displayName": "RetroArch", "executable": "/r",
             "mediaDirectories": [["path": "/playlists"]], "artworkDirectories": ["/thumbs"]],
            ["id": "dolphin", "displayName": "Dolphin", "executable": "/w",
             "mediaDirectories": [["path": "/roms/Wii"], ["path": "/discs"]]],
            ["id": "libretro", "displayName": "Built-in Player", "executable": "/p",
             "mediaDirectories": [["path": "/mixed"]]],
        ],
        "cabinetScreenIndex": 0,
    ]

    private func decode(_ object: [String: Any]) throws -> AppConfig {
        try PropertyListDecoder.forConfig().decode(
            AppConfig.self,
            from: PropertyListSerialization.data(fromPropertyList: object, format: .xml, options: 0)
        )
    }

    private func plist(_ config: AppConfig) throws -> [String: Any] {
        let data = try PropertyListEncoder().encode(config)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func platform(_ key: String, in config: AppConfig) throws -> PlatformConfig {
        try XCTUnwrap(config.platforms.first { $0.key == key }, key)
    }

    private func scanned(_ config: AppConfig) -> [String: Set<MediaDirectoryConfig>] {
        Dictionary(uniqueKeysWithValues: config.emulatorsWithPlatformFolders.map { ($0.id, Set($0.mediaDirectories)) })
    }

    func testOldConfigsHandTheirFoldersToPlatforms() throws {
        let config = try decode(legacy)
        XCTAssertEqual(try platform("psx", in: config).gameDirectories, ["/ps1"])
        XCTAssertEqual(try platform("arcade", in: config), PlatformConfig(key: "arcade", gameDirectories: ["/sets"], artworkDirectories: ["/snap"]))
        XCTAssertEqual(try platform("genesis", in: config).gameDirectories, ["/md"])
        XCTAssertEqual(try platform("c64", in: config).console.title, "C64")
        XCTAssertEqual(try platform("wii", in: config).gameDirectories, ["/roms/Wii", "/discs"])
        XCTAssertEqual(try platform("gamecube", in: config).gameDirectories, ["/discs"], "a folder named after one console is that one's")
        XCTAssertEqual(config.consoleEmulators, ["genesis": "mame"], "MAME ran these games and goes on doing so")
        XCTAssertEqual(config.emulators.map { $0.mediaDirectories.map(\.path) }, [[], [], ["/playlists"], [], ["/mixed"]])
        XCTAssertEqual(config.emulators.map(\.artworkDirectories), [[], [], ["/thumbs"], [], []])
    }

    func testTheBundledPlayersPathIsNeverKept() throws {
        let config = try decode(legacy)
        let player = try XCTUnwrap(config.emulators.first { $0.id == BackendID.libretro })
        XCTAssertEqual(player.executable, "/fake/OmniEmu.app/Contents/Helpers/OmniEmuPlayer.app/Contents/MacOS/OmniEmuPlayer", "wherever the running OmniEmu is")

        let stored = try XCTUnwrap(try plist(config)["emulators"] as? [[String: Any]])
        let paths = Dictionary(uniqueKeysWithValues: stored.map { ($0["id"] as? String ?? "", $0["executable"] as? String) })
        XCTAssertEqual(paths["libretro"], "")
        XCTAssertEqual(paths["duckstation"], "/d")
    }

    func testEveryFolderIsStillScannedByTheEmulatorThatRunsItsPlatform() throws {
        XCTAssertEqual(scanned(try decode(legacy)), [
            "duckstation": [],
            "mame": [MediaDirectoryConfig(path: "/md", group: "megadriv"), MediaDirectoryConfig(path: "/c64", group: "c64")],
            "retroarch": [MediaDirectoryConfig(path: "/playlists")],
            "dolphin": [],
            "libretro": [
                MediaDirectoryConfig(path: "/ps1", group: "psx"), MediaDirectoryConfig(path: "/sets", group: "arcade"),
                MediaDirectoryConfig(path: "/roms/Wii", group: "wii"), MediaDirectoryConfig(path: "/discs", group: "wii"),
                MediaDirectoryConfig(path: "/discs", group: "gamecube"), MediaDirectoryConfig(path: "/mixed"),
            ],
        ])
        var picked = try decode(legacy)
        picked.consoleEmulators.merge(["psx": "duckstation", "arcade": "mame", "wii": "dolphin", "gamecube": "dolphin"]) { $1 }
        XCTAssertEqual(scanned(picked), [
            "duckstation": [MediaDirectoryConfig(path: "/ps1")],
            "mame": [
                MediaDirectoryConfig(path: "/sets"),
                MediaDirectoryConfig(path: "/md", group: "megadriv"),
                MediaDirectoryConfig(path: "/c64", group: "c64"),
            ],
            "retroarch": [MediaDirectoryConfig(path: "/playlists")],
            "dolphin": [MediaDirectoryConfig(path: "/roms/Wii"), MediaDirectoryConfig(path: "/discs")],
            "libretro": [MediaDirectoryConfig(path: "/mixed")],
        ])
    }

    func testSavedPlatformsLoadUnchanged() throws {
        var config = try decode(legacy)
        config.platforms.removeAll { $0.key == "nes" }
        let loaded = try decode(plist(config))
        XCTAssertEqual(loaded.platforms, config.platforms, "a removed platform stays removed")
        XCTAssertEqual(loaded.consoleEmulators, config.consoleEmulators)
        XCTAssertEqual(loaded.emulators.map(\.mediaDirectories), config.emulators.map(\.mediaDirectories))
    }

    /// An older OmniEmu drops the keys it does not know when it saves.
    func testFoldersSurviveASaveByAnOlderOmniEmu() throws {
        var config = try decode(legacy)
        config.platforms.append(PlatformConfig(key: "nes", gameDirectories: ["/nes"]))
        config.platforms = config.platforms.reduce(into: []) { result, platform in
            if let index = result.firstIndex(where: { $0.key == platform.key }) {
                result[index] = platform
            } else {
                result.append(platform)
            }
        }
        var old = try plist(config)
        old["platforms"] = nil
        old["emulators"] = try XCTUnwrap(old["emulators"] as? [[String: Any]]).map {
            $0.filter { !$0.key.hasPrefix("own") }
        }
        let loaded = try decode(old)
        XCTAssertEqual(scanned(loaded), scanned(config))
        XCTAssertEqual(try platform("nes", in: loaded).gameDirectories, ["/nes"])
        XCTAssertEqual(loaded.emulators.last?.mediaDirectories.map(\.path), ["/mixed"])
    }

    func testOnlyNewlyFoundEmulatorsAddPlatforms() throws {
        let root = fs.temporaryDirectory.appendingPathComponent("OmniEmuPlatforms-\(UUID().uuidString)")
        defer { try? fs.removeItem(at: root) }
        let paths = AppPaths(supportDirectory: root, cacheDirectory: root)
        var config = try decode(legacy)
        config.configDirectory = root
        config.paths = paths
        config.platforms.removeAll { $0.key == "psx" }
        try config.save(fs: fs)

        let found = EmulatorConfig(id: "pcsx2", displayName: "PCSX2", executable: "/2", mediaDirectories: [MediaDirectoryConfig(path: "/ps2")])
        let loaded = AppConfig.load(fs: fs, paths: paths, application: ConfigSurroundings.fixture.application, detectEmulators: { _ in [found] })
        XCTAssertEqual(try platform("ps2", in: loaded).gameDirectories, ["/ps2"])
        XCTAssertNil(loaded.platforms.first { $0.key == "psx" })
        XCTAssertEqual(loaded.emulators.last?.mediaDirectories, [])
    }
}
