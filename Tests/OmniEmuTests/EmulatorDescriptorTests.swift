import XCTest
@testable import OmniEmu

/// What the emulators' and guns' descriptors decide, and that the code
/// reading them follows the descriptor alone.
final class EmulatorDescriptorTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/fake/home")

    func testOnlyArcadeGamesAreSets() {
        XCTAssertEqual(EmulatorBackend.all.filter(\.listsSets).map(\.id), [BackendID.mame])
        XCTAssertTrue(EmulatorBackend.listsSets(emulatorID: BackendID.mame, consoleKey: "arcade"))
        XCTAssertTrue(EmulatorBackend.listsSets(emulatorID: BackendID.libretro, consoleKey: "arcade"))
        XCTAssertFalse(EmulatorBackend.listsSets(emulatorID: BackendID.libretro, consoleKey: "nes"))
        XCTAssertFalse(EmulatorBackend.listsSets(emulatorID: BackendID.pcsx2, consoleKey: "ps2"))
        XCTAssertFalse(EmulatorBackend.listsSets(emulatorID: "unknown", consoleKey: "arcade"))
    }

    func testEmulatorsWithAMenuOrAResumeStateSaySo() {
        func ids(_ has: (EmulatorBackend) -> Bool) -> Set<String> { Set(EmulatorBackend.all.filter(has).map(\.id)) }
        XCTAssertEqual(
            ids { $0.menuShortcut != nil },
            [BackendID.duckStation, BackendID.pcsx2, BackendID.retroArch, BackendID.rpcs3, BackendID.mame]
        )
        XCTAssertEqual(ids { $0.resumeState != nil }, [BackendID.duckStation, BackendID.pcsx2, BackendID.retroArch])
    }

    func testEveryEmulatorIsFoundOrShips() {
        for backend in EmulatorBackend.all {
            XCTAssertNotEqual(backend.detection == nil, backend.bundledExecutable == nil, backend.id)
        }
    }

    func testDetectionAsksOnlyTheBackendsDescriptor() {
        var backend = EmulatorBackend(
            id: "new", displayName: "New", makeProvider: { _, _ in nil }, consoles: []
        )
        XCTAssertEqual(EmulatorDetector.detect(fs: FakeFS(), home: home, application: home, backends: [backend]).count, 0)
        backend.detection = EmulatorDetection(find: { place in
            .init(executable: place.home.path + "/new", gameFolders: ["/a", "/b", "/a"], extraArgs: ["-x"])
        })
        let found = EmulatorDetector.detect(fs: FakeFS(), home: home, application: home, backends: [backend])
        XCTAssertEqual(found.map(\.id), ["new"])
        XCTAssertEqual(found.first?.displayName, "New")
        XCTAssertEqual(found.first?.executable, "/fake/home/new")
        XCTAssertEqual(found.first?.mediaDirectories.map(\.path), ["/a", "/b"])
        XCTAssertEqual(found.first?.extraArgs, ["-x"])
        XCTAssertNil(EmulatorDetector.config(for: backend, executable: "/other"), "it cannot be set up by hand")
    }

    func testAChosenMAMEIsSetUpLikeAFoundOne() {
        let chosen = EmulatorDetector.config(for: .mame, executable: "/opt/mame/mame")
        XCTAssertEqual(chosen?.id, BackendID.mame)
        XCTAssertEqual(chosen?.displayName, "MAME")
        XCTAssertEqual(chosen?.mediaDirectories.map(\.path), ["/opt/mame/roms"])
        XCTAssertEqual(chosen?.extraArgs, ["-artwork_crop", "-fallback_artwork", "omniemu-fallback"])
        XCTAssertEqual(chosen?.lightgunExtraArgs, ["-lightgun"])
        XCTAssertEqual(EmulatorBackend.all.filter { $0.detection?.installation != nil }.map(\.id), [BackendID.mame])
    }

    func testMigrationIsTheBackendsOwn() {
        var stale = EmulatorConfig(id: BackendID.mame, displayName: "MAME", executable: "/m", extraArgs: ["-fullscreen"])
        XCTAssertTrue(EmulatorBackend.mame.migrate(&stale))
        XCTAssertEqual(stale.extraArgs, ["-artwork_crop", "-fallback_artwork", "omniemu-fallback"])
        XCTAssertFalse(EmulatorBackend.mame.migrate(&stale), "a migrated entry stays as it is")
        var other = EmulatorConfig(id: BackendID.pcsx2, displayName: "PCSX2", executable: "/p", extraArgs: ["-fullscreen"])
        XCTAssertFalse(EmulatorBackend.pcsx2.migrate(&other))
        XCTAssertEqual(other.extraArgs, ["-fullscreen"])
    }

    // MARK: - Light guns

    func testAGameGetsTheGunItWasMadeFor() {
        let expected: [(console: String, title: String, gun: String?)] = [
            ("nes", "Duck Hunt", ConsoleGunCatalog.zapperKey),
            ("snes", "Battle Clash", ConsoleGunCatalog.superScopeKey),
            ("snes", "LETHAL ENFORCERS (USA)", ConsoleGunCatalog.snesJustifierKey),
            ("genesis", "T2: The Arcade Game", ConsoleGunCatalog.menacerKey),
            ("genesis", "Snatcher", ConsoleGunCatalog.menacerKey),
            ("genesis", "Lethal Enforcers II", ConsoleGunCatalog.genesisJustifierKey),
            ("segacd", "Snatcher (USA)", ConsoleGunCatalog.genesisJustifierKey),
            ("segacd", "Lethal Enforcers", ConsoleGunCatalog.genesisJustifierKey),
            ("segacd", "Corpse Killer", ConsoleGunCatalog.menacerKey),
            ("sms", "Safari Hunt", ConsoleGunCatalog.phaserKey),
            ("psx", "Time Crisis", ConsoleGunCatalog.gunConKey),
            ("psx", "Area 51", ConsoleGunCatalog.playStationJustifierKey),
            ("psx", "Crypt Killer", ConsoleGunCatalog.playStationJustifierKey),
            ("psx", "Project - Horned Owl", ConsoleGunCatalog.playStationJustifierKey),
            ("psx", "Die Hard Trilogy", ConsoleGunCatalog.playStationJustifierKey),
            ("psx", "Die Hard Trilogy 2 - Viva Las Vegas", ConsoleGunCatalog.gunConKey),
            ("ps2", "Area 51", ConsoleGunCatalog.gunCon2Key),
            ("ps2", "Cocoto Funfair", ConsoleGunCatalog.playStation2GunConKey),
            ("saturn", "Virtua Cop", ConsoleGunCatalog.stunnerKey),
            ("dreamcast", "Confidential Mission", ConsoleGunCatalog.dreamcastKey),
            ("wii", "Ghost Squad", ConsoleGunCatalog.wiiRemoteKey),
            ("ps3", "The Shoot", ConsoleGunCatalog.moveKey),
            ("arcade", "Lethal Enforcers", ConsoleGunCatalog.arcadeKey),
            ("gba", "Snatcher", nil),
        ]
        for row in expected {
            XCTAssertEqual(LibretroLightGun.gun(consoleKey: row.console, title: row.title)?.key, row.gun, "\(row)")
        }
    }

    /// The two tables describe the same guns: a gun plays on the consoles
    /// its controller plugs into, and one gun per console takes the games no
    /// other is made for.
    func testGunsAgreeWithTheControllerCatalogue() throws {
        for gun in LibretroLightGun.all {
            let catalogued = try XCTUnwrap(ConsoleGunCatalog.gun(forKey: gun.key), gun.key)
            XCTAssertEqual(Set(gun.games.keys), Set(catalogued.consoleKeys), gun.key)
        }
        for console in Set(LibretroLightGun.all.flatMap(\.games.keys)) {
            XCTAssertEqual(LibretroLightGun.all.filter { $0.games[console] == .others }.count, 1, console)
        }
    }
}
