import XCTest
@testable import OmniEmu

/// Made-up titles with only what tells them apart.
private enum WiiUFixtures {
    static let game = "00050000101C9500", update = "0005000E101C9500", addOn = "0005000C101C9500"

    static func addTitle(_ folder: String, id: String, name: String = "", japanese: String = "", to fs: FakeFS) {
        for part in ["", "/code", "/content", "/meta"] { fs.addDir(folder + part) }
        fs.write("\(folder)/code/game.rpx", "x")
        fs.write("\(folder)/meta/meta.xml", """
        <?xml version="1.0" encoding="utf-8"?>
        <menu type="complex" access="777">
          <title_id type="hexBinary" length="8">\(id)</title_id>
          <longname_ja type="string" length="512">\(japanese)</longname_ja>
          <longname_en type="string" length="512">\(name)</longname_en>
        </menu>
        """)
    }

    static func addDownload(_ folder: String, id: UInt64, to fs: FakeFS) throws {
        fs.addDir(folder)
        let list = Data(count: 0x18C) + Data((0 ..< 8).map { UInt8(truncatingIfNeeded: id >> (56 - 8 * $0)) }) + Data(count: 64)
        try fs.writeData(list, to: URL(fileURLWithPath: "\(folder)/title.tmd", isDirectory: false), options: [])
        fs.write("\(folder)/00000000.app", "x")
    }
}

@MainActor
final class CemuProviderTests: XCTestCase {
    private let fs = FakeFS(strict: true)

    private func provider(process: ProcessLaunching = IdleProcess()) -> CemuProvider {
        CemuProvider(
            config: EmulatorConfig(
                id: BackendID.cemu, displayName: "Cemu", executable: "/fake/Cemu",
                mediaDirectories: [MediaDirectoryConfig(path: "/wiiu")], extraArgs: ["-f"]
            ),
            fs: fs,
            scanner: WiiUGameScannerImpl(label: "test", mediaScanner: MediaScannerImpl(fs: fs), fs: fs),
            processLauncher: process, inheritedEnvironment: [:]
        )
    }

    func testListsEveryKindOfGameAndNothingElse() async throws {
        fs.addDir("/wiiu")
        for file in ["Mario Kart 8 (USA) [AMKE01].wux", "Splatoon (Europe).wud", "Pikmin 3.wua", "Homebrew.wuhb", "notes.txt"] {
            fs.write("/wiiu/\(file)", "x")
        }
        WiiUFixtures.addTitle("/wiiu/BOTW", id: WiiUFixtures.game, name: "The Legend of Zelda\nBreath of the Wild", to: fs)
        WiiUFixtures.addTitle("/wiiu/Japan only", id: WiiUFixtures.game, japanese: "ゼルダ", to: fs)
        WiiUFixtures.addTitle("/wiiu/BOTW update", id: WiiUFixtures.update, name: "Update", to: fs)
        WiiUFixtures.addTitle("/wiiu/BOTW extras", id: WiiUFixtures.addOn, name: "Add-on", to: fs)
        try WiiUFixtures.addDownload("/wiiu/Nano Assault", id: 0x0005_0000_1010_0000, to: fs)
        try WiiUFixtures.addDownload("/wiiu/Nano update", id: 0x0005_000E_1010_0000, to: fs)
        try WiiUFixtures.addDownload("/wiiu/A Wii channel", id: 0x0001_0001_4841_4141, to: fs)

        let provider = provider()
        let games = await withCheckedContinuation { continuation in provider.loadGames { continuation.resume(returning: $0) } }

        XCTAssertEqual(games.map(\.title).sorted(), [
            "Homebrew", "Mario Kart 8", "Nano Assault", "Pikmin 3", "Splatoon", "The Legend of Zelda Breath of the Wild", "ゼルダ",
        ])
        XCTAssertEqual(Set(games.map(\.systemKey)), ["cemu:wiiu"])
        XCTAssertEqual(Set(games.map(\.consoleTitle)), ["Wii U"])
    }

    func testATitleThatCannotBeReadStaysInTheLibrary() {
        for part in ["", "/code", "/content", "/meta"] { fs.addDir("/wiiu/Game\(part)") }
        let folder = WiiUTitleFolder(at: URL(fileURLWithPath: "/wiiu/Game", isDirectory: true), fs: fs)
        XCTAssertEqual(folder?.isGame, true)
        XCTAssertNil(folder?.title)
        XCTAssertNil(WiiUTitleFolder(at: URL(fileURLWithPath: "/wiiu", isDirectory: true), fs: fs))
    }

    func testStartsFilesFoldersAndDownloads() throws {
        final class Recorder: ProcessLaunching {
            let isRunning = false
            let launchedPID: Int32? = nil
            private(set) var arguments: [String] = []
            func launch(
                executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
                onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
            ) -> Bool {
                self.arguments = arguments
                return true
            }
            func terminate() {}
        }
        fs.addDir("/wiiu")
        fs.write("/wiiu/Pikmin 3.wua", "x")
        WiiUFixtures.addTitle("/wiiu/BOTW", id: WiiUFixtures.game, to: fs)
        try WiiUFixtures.addDownload("/wiiu/Nano", id: 0x0005_0000_1010_0000, to: fs)
        let process = Recorder(), launcher = provider(process: process).launcher
        for (media, opened) in [("Pikmin 3.wua", "Pikmin 3.wua"), ("BOTW", "BOTW"), ("Nano", "Nano/title.tmd")] {
            launcher.launch(.fixture(mediaPath: "/wiiu/\(media)"), lightGuns: false)
            XCTAssertEqual(process.arguments, ["-f", "-g", "/wiiu/\(opened)"])
        }
    }

    func testIsFoundWithItsGameFolders() {
        let fs = FakeFS()
        fs.addFile("/Applications/Cemu.app/Contents/MacOS/Cemu")
        fs.write("/fake/home/Library/Application Support/Cemu/settings.xml", """
        <?xml version="1.0" encoding="UTF-8"?>
        <content><mlc_path></mlc_path><GamePaths><Entry>/games/Wii U</Entry><Entry>/more &amp; more</Entry></GamePaths>
        <RecentLaunchFiles><Entry>/games/a.wua</Entry></RecentLaunchFiles></content>
        """)
        let detected = EmulatorDetector.detect(
            fs: fs, home: URL(fileURLWithPath: "/fake/home", isDirectory: true), application: ConfigSurroundings.fixture.application
        )
        XCTAssertEqual(detected.map(\.id), [BackendID.cemu])
        XCTAssertEqual(detected.first?.mediaDirectories.map(\.path), ["/games/Wii U", "/more & more"])
        XCTAssertEqual(detected.first?.extraArgs, ["-f"])
    }

    func testDamagedSettingsGiveWhatCanBeRead() {
        XCTAssertEqual(CemuSettingsParser.directoryPaths(""), [])
        XCTAssertEqual(CemuSettingsParser.directoryPaths("<content><GamePaths><Entry>/a</Entry><Entry>/b"), ["/a"])
        XCTAssertEqual(CemuSettingsParser.directoryPaths("<content><GamePaths><Entry>relative</Entry></GamePaths></content>"), [])
    }
}

/// What dropping a Wii U game does.
final class WiiUImportTests: XCTestCase {
    private let fs = FakeFS(strict: true)

    func testFileTypesTellTheConsole() {
        let identifier = LibretroGameIdentifierImpl(zipReader: UnreadableGameFiles(), discReader: UnreadableGameFiles(), files: fs)
        let detector = FileTypeDetectorImpl(identifier: identifier, files: fs)
        for type in ["wua", "wud", "WUX", "wuhb", "rpx"] {
            XCTAssertEqual(detector.detect(URL(fileURLWithPath: "/d/a.\(type)", isDirectory: false)), .certain("wiiu"), type)
        }
    }
}
