import XCTest
@testable import OmniEmu

/// Bytes of a disc's first 0x80: id, console magic, title.
private func discHeader(_ gameID: String, wii: Bool = false, title: String = "") -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: 0x80)
    bytes.replaceSubrange(0 ..< gameID.utf8.count, with: Array(gameID.utf8))
    if wii {
        bytes.replaceSubrange(0x18 ..< 0x1C, with: [0x5D, 0x1C, 0x9E, 0xA3])
    } else {
        bytes.replaceSubrange(0x1C ..< 0x20, with: [0xC2, 0x33, 0x9F, 0x3D])
    }
    bytes.replaceSubrange(0x20 ..< 0x20 + title.utf8.count, with: Array(title.utf8))
    return bytes
}

/// `prefix` padded with zeros to `offset`, then `payload`.
private func container(_ prefix: [UInt8], payloadAt offset: Int, _ payload: [UInt8]) -> [UInt8] {
    prefix + [UInt8](repeating: 0, count: offset - prefix.count) + payload
}

// MARK: - Images

final class NintendoDiscImageTests: XCTestCase {
    private func disc(in bytes: [UInt8]) -> NintendoDisc? {
        NintendoDiscImage.disc { offset, count in
            guard offset < UInt64(bytes.count) else { return [] }
            return Array(bytes[Int(offset)...].prefix(count))
        }
    }

    private let kart = NintendoDisc(platform: .gameCube, gameID: "GM4P01", title: "Mario Kart", settingsName: "GM4P01r0")

    func testReadsPlainDiscsOfBothConsoles() {
        XCTAssertEqual(disc(in: discHeader("GM4P01", title: "Mario Kart")), kart)
        XCTAssertEqual(
            disc(in: discHeader("RSPE01", wii: true, title: "Wii Sports")),
            NintendoDisc(platform: .wii, gameID: "RSPE01", title: "Wii Sports", settingsName: "RSPE01r0")
        )
    }

    func testReadsTheDiscHeaderInsideEachContainer() {
        let header = discHeader("GM4P01", title: "Mario Kart")
        XCTAssertEqual(disc(in: container(Array("RVZ\u{1}".utf8), payloadAt: 0x58, header)), kart)
        XCTAssertEqual(disc(in: container(Array("WIA\u{1}".utf8), payloadAt: 0x58, header)), kart)
        XCTAssertEqual(disc(in: container(Array("CISO".utf8) + [0, 0, 0x20, 0, 1], payloadAt: 0x8000, header)), kart)
        XCTAssertEqual(
            disc(in: container(Array("WBFS".utf8) + [0, 0, 0, 0, 9, 21, 0, 0, 1], payloadAt: 0x200, header)),
            kart
        )
    }

    func testGCZTellsTheConsoleOnly() {
        let magic: [UInt8] = [0x01, 0xC0, 0x0B, 0xB1]
        XCTAssertEqual(
            disc(in: container(magic + [1], payloadAt: 0x80, [])),
            NintendoDisc(platform: .wii, gameID: nil, title: nil)
        )
        XCTAssertEqual(disc(in: container(magic + [0], payloadAt: 0x80, []))?.platform, .gameCube)
    }

    func testGCZDiscHeadersAreUnpacked() throws {
        var header = discHeader("GM4P01", title: "Mario Kart")
        header[7] = 2
        let block = header + [UInt8](repeating: 0, count: 0x4000 - header.count)
        // Apple's zlib is the bare stream; the file format frames it.
        let stream = [0x78, 0x9C] + [UInt8](try (Data(block) as NSData).compressed(using: .zlib) as Data) + [0, 0, 0, 0]
        func le(_ value: Int, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(value >> ($0 * 8) & 0xFF) } }
        let head: [UInt8] = [0x01, 0xC0, 0x0B, 0xB1] + le(0, 4) + le(stream.count * 2, 8) + le(0x8000, 8) + le(0x4000, 4) + le(2, 4)
        let table = le(0, 8) + le(stream.count, 8) + le(0, 8)
        let found = disc(in: head + table + stream + stream + [UInt8](repeating: 0, count: 0x80))
        XCTAssertEqual(found?.settingsName, "GM4P01r2")
        XCTAssertEqual(found?.title, "Mario Kart")
    }

    func testWADsAreGamesOnlyWhenTheyAreChannels() {
        func wad(titleType: [UInt8]) -> [UInt8] {
            // Header 0x20, certificates 0xA00, ticket 0x2A4: metadata at
            // 0x40 + 0xA00 + 0x2C0.
            let head: [UInt8] = [0, 0, 0, 0x20, 0x49, 0x73, 0, 0, 0, 0, 0x0A, 0, 0, 0, 0, 0, 0, 0, 0x02, 0xA4]
            let rest = [UInt8](repeating: 0, count: 4) + Array("01".utf8) + [UInt8](repeating: 0, count: 0x42) + [1, 2]
            return container(head, payloadAt: 0xD00 + 0x18C, titleType + Array("WALE".utf8) + rest)
        }
        XCTAssertEqual(
            disc(in: wad(titleType: [0, 1, 0, 1])),
            NintendoDisc(platform: .wii, gameID: "WALE", title: nil, settingsName: "WALE01r258")
        )
        XCTAssertNil(disc(in: wad(titleType: [0, 0, 0, 1])), "system software")
    }

    func testOtherAndDamagedFilesAreNoDiscs() {
        XCTAssertNil(disc(in: []))
        XCTAssertNil(disc(in: [UInt8](repeating: 0, count: 0x9000)), "another console's .iso")
        XCTAssertNil(disc(in: container(Array("RVZ\u{1}".utf8), payloadAt: 0x90, [])))
        XCTAssertNil(disc(in: container(Array("WBFS".utf8) + [0, 0, 0, 0, 255, 21, 0, 0, 1], payloadAt: 0x400, [])))
        XCTAssertNil(NintendoDiscReaderImpl().disc(at: URL(fileURLWithPath: "/nonexistent/a.iso")))
    }
}

// MARK: - Provider

@MainActor
final class DolphinProviderTests: XCTestCase {
    private struct StubDiscs: NintendoDiscReading {
        var discs: [String: NintendoDisc] = [:]

        func disc(at url: URL) -> NintendoDisc? { discs[url.lastPathComponent] }
    }

    private final class RecordingProcess: ProcessLaunching {
        let isRunning = false
        let launchedPID: Int32? = nil
        private(set) var arguments: [String] = []

        func launch(
            executable: URL,
            arguments: [String],
            workingDirectory: URL?,
            environment: [String: String]?,
            label: String,
            onTermination: @escaping @MainActor () -> Void,
            onFailure: @escaping @MainActor (Error) -> Void
        ) -> Bool {
            self.arguments = arguments
            return true
        }

        func terminate() {}
    }

    func testListsEachImageUnderItsOwnConsole() async {
        let fs = FakeFS()
        for name in ["Kart (Europe) (En,Fr).rvz", "Ghost Squad (Europe).wbfs", "Ridge Racer (USA).iso", "Packed.7z"] {
            fs.addFile("/games/\(name)")
        }
        let provider = DolphinProvider(
            config: EmulatorConfig(
                id: BackendID.dolphin,
                displayName: "Dolphin",
                executable: "/fake/Dolphin",
                mediaDirectories: [MediaDirectoryConfig(path: "/games")]
            ),
            padConfig: .fixture(fs: fs),
            mediaScanner: MediaScannerImpl(fs: fs),
            discReader: StubDiscs(discs: [
                "Kart (Europe) (En,Fr).rvz": NintendoDisc(platform: .gameCube, gameID: "GM4P01", title: nil),
                "Ghost Squad (Europe).wbfs": NintendoDisc(platform: .wii, gameID: "RGSP8P", title: nil),
            ]),
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }

        XCTAssertEqual(games.map(\.title), ["Ghost Squad", "Kart"])
        XCTAssertEqual(games.map(\.systemKey), ["dolphin:wii", "dolphin:gamecube"])
        XCTAssertEqual(games.map(\.consoleKey), ["wii", "gamecube"])
        XCTAssertEqual(games.map(\.consoleTitle), ["Wii", "GameCube"])
        XCTAssertEqual(games.map(\.serial), ["RGSP8P", "GM4P01"])
        XCTAssertEqual(games.map(\.isLightGun), [true, false])
    }

    func testTitles() {
        let disc = NintendoDisc(platform: .wii, gameID: "RSPE01", title: "Wii Sports")
        let cases = [
            "Spider-Man (Europe) (Rev 1)": "Spider-Man",
            "Killer7 (Europe) (En,Fr,De) (Disc 2)": "Killer7 (Disc 2)",
            "Mario Kart - Double Dash!! (Europe)": "Mario Kart - Double Dash!!",
            "RSPE01": "Wii Sports",
            "rspe01": "Wii Sports",
            "[RSPE01]": "Wii Sports",
        ]
        for (name, title) in cases {
            XCTAssertEqual(DolphinProvider.title(for: name, disc: disc), title, name)
        }
    }

    func testLaunchPassesTheGameToExec() {
        let process = RecordingProcess()
        let provider = DolphinProvider(
            config: EmulatorConfig(id: BackendID.dolphin, displayName: "Dolphin", executable: "/fake/Dolphin", extraArgs: ["--batch"]),
            padConfig: .fixture(fs: FakeFS()),
            mediaScanner: MediaScannerImpl(fs: FakeFS()),
            discReader: UnreadableGameFiles(),
            wiiRemotes: NoWiiRemotes(),
            processLauncher: process,
            inheritedEnvironment: [:]
        )

        provider.launcher.launch(.fixture(mediaPath: "/games/Kart.rvz"), lightGuns: false)

        XCTAssertEqual(process.arguments, ["--batch", "--exec", "/games/Kart.rvz"])
    }

    func testBothConsolesAreConfiguredAndHaveThumbnails() {
        XCTAssertEqual(
            EmulatorBackend.dolphin.consoles,
            [DolphinProvider.gameCube, DolphinProvider.wii]
        )
        XCTAssertEqual(ConsoleCatalog.directoryName(forConsoleKey: "gamecube"), "Nintendo - GameCube")
        XCTAssertEqual(ConsoleCatalog.directoryName(forConsoleKey: "wii"), "Nintendo - Wii")
    }
}

// MARK: - Covers

final class NintendoDiscCoverAgentTests: XCTestCase {
    func testCoversComeFromTheDiscsOwnRegionFirst() {
        let game = GameDefinition.fixture(emulatorID: BackendID.dolphin, serial: "GM4P01", consoleKey: "gamecube")
        XCTAssertEqual(
            NintendoDiscCoverAgent().artworkCandidates(for: AgentQuery(game: game)).first?.url.absoluteString,
            "https://art.gametdb.com/wii/cover/EN/GM4P01.png"
        )
        XCTAssertEqual(NintendoDiscCoverAgent.regions(forGameID: "RSPE01"), ["US", "EN", "JA"])
        XCTAssertEqual(NintendoDiscCoverAgent.regions(forGameID: "GHNX71").first, "EN")
    }

    func testOtherConsolesAndUnidentifiedDiscsHaveNone() {
        let agent = NintendoDiscCoverAgent()
        XCTAssertFalse(agent.supports(.fixture(serial: "SLUS-20915", consoleKey: "ps2")))
        XCTAssertEqual(agent.artworkCandidates(for: AgentQuery(game: .fixture(consoleKey: "wii"))), [])
        XCTAssertNil(agent.pageURL(serial: "SLUS-20915", consoleKey: "ps2"))
    }
}

// MARK: - Detection

final class DolphinDetectionTests: XCTestCase {
    func testDetectsTheAppAndItsGameDirectories() {
        let fs = FakeFS()
        fs.addFile("/Applications/Dolphin.app/Contents/MacOS/Dolphin")
        fs.write(
            "/fake/home/Library/Application Support/Dolphin/Config/Dolphin.ini",
            "[General]\nISOPath1 = /games/wii\nISOPath0 = /games/gamecube\nISOPath2 = /removed\nISOPaths = 2\n[DSP]\nISOPath0 = /no\n"
        )

        let detected = EmulatorDetector.detect(
            fs: fs, home: URL(fileURLWithPath: "/fake/home", isDirectory: true), application: ConfigSurroundings.fixture.application
        )

        XCTAssertEqual(detected.map(\.id), [BackendID.dolphin])
        XCTAssertEqual(detected.first?.mediaDirectories.map(\.path), ["/games/gamecube", "/games/wii"])
        XCTAssertEqual(detected.first?.extraArgs.first, "--batch")
    }

    func testAConfigWithoutDirectoriesYieldsNone() {
        XCTAssertEqual(DolphinConfigParser.directoryPaths("[DSP]\nDSPThread = True\n"), [])
    }
}
