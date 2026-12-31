import Clocks
import XCTest
@testable import OmniEmu

/// Real files in a temporary folder; its "share" half stands for the drive.
@MainActor
final class LocalGameTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private var root = URL(fileURLWithPath: "/")
    private var share: URL { root.appendingPathComponent("share/PlayStation", isDirectory: true) }
    private var local: URL { root.appendingPathComponent("local", isDirectory: true) }
    private var recovered: URL { root.appendingPathComponent("recovered", isDirectory: true) }

    override func setUp() async throws {
        root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: share, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? fs.removeItem(at: root) }

    private func write(_ text: String, _ path: String) throws {
        let url = share.appendingPathComponent(path)
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(Data(text.utf8), to: url, options: [])
    }

    private func read(_ url: URL) -> String? { (try? fs.readData(from: url)).map { String(decoding: $0, as: UTF8.self) } }

    private func store(processID: Int32 = 1, free: Int64 = 1 << 40, isRemote: Bool = true) -> LocalGameStoreImpl {
        LocalGameStoreImpl(
            root: local, recovered: recovered, disk: fs, clock: DateClockImpl(), processID: processID, isRemote: { _ in isRemote }, freeSpace: { _ in free }
        )
    }

    private func game(_ path: String, title: String = "Game") -> GameDefinition {
        .fixture(shortName: path, title: title, mediaPath: share.appendingPathComponent(path).path)
    }

    private func filesLeft() -> [String] { fs.paths(below: local) }

    // MARK: - What belongs to a game

    func testDiscsBringTheirTracksAndCompanions() throws {
        try write("FILE \"a (Track 1).bin\" BINARY\nFILE \"a (Track 2).bin\" BINARY\n", "a.cue")
        for name in ["a (Track 1).bin", "a (Track 2).bin", "a.sbi", "a.png", "b.sbi"] { try write("x", name) }
        try write("a.cue\nc.gdi\n", "set.m3u")
        try write("2\n1 0 4 2352 track01.bin 0\n2 600 0 2352 \"track 02.raw\" 0\n", "c.gdi")
        try write("x", "track01.bin")
        try write("x", "track 02.raw")
        XCTAssertEqual(
            Set(try GameFileSet(game: share.appendingPathComponent("a.cue"), on: fs).files.map(\.path)),
            ["a.cue", "a (Track 1).bin", "a (Track 2).bin", "a.sbi"]
        )
        XCTAssertEqual(
            Set(try GameFileSet(game: share.appendingPathComponent("set.m3u"), on: fs).files.map(\.path)),
            ["set.m3u", "a.cue", "a (Track 1).bin", "a (Track 2).bin", "c.gdi", "track01.bin", "track 02.raw"]
        )
    }

    func testFoldersComeWholeWithoutMacClutter() throws {
        for name in ["g/PS3_GAME/EBOOT.BIN", "g/PS3_GAME/._EBOOT.BIN", "g/.DS_Store"] { try write("x", name) }
        try fs.createDirectory(at: share.appendingPathComponent("g/EMPTY"), withIntermediateDirectories: true)
        let set = try GameFileSet(game: share.appendingPathComponent("g"), on: fs)
        XCTAssertEqual(set.files.map(\.path), ["g/PS3_GAME/EBOOT.BIN"])
        XCTAssertTrue(set.directories.contains("g/EMPTY"))
    }

    func testFilesElsewhereAndArchiveMembers() throws {
        try write("FILE \"../x.bin\" BINARY\n", "a.cue")
        XCTAssertThrowsError(try GameFileSet(game: share.appendingPathComponent("a.cue"), on: fs))
        try write("x", "g.zip")
        XCTAssertEqual(try GameFileSet(game: share.appendingPathComponent("g.zip#g.nes"), on: fs).files.map(\.path), ["g.zip"])
    }

    // MARK: - Copying

    func testGamesOnThisMacStayWhereTheyAre() async throws {
        try write("x", "a.iso")
        let game = game("a.iso")
        let same = try await store(isRemote: false).localGame(for: game) { _ in XCTFail("copied") }
        XCTAssertEqual(same.mediaURL, game.mediaURL)
        XCTAssertEqual(filesLeft(), [])
    }

    func testCopyIsReusedUntilTheOriginalChangesAndGoneAfterwards() async throws {
        try write("one", "a.iso")
        let store = store()
        let game = game("a.iso")
        let first = try await store.localGame(for: game) { _ in }
        XCTAssertEqual(first.id, game.id)
        XCTAssertEqual(read(first.mediaURL), "one")
        XCTAssertEqual(first.mediaURL.deletingLastPathComponent().lastPathComponent, "PlayStation")
        store.gameEnded(game)
        let again = try await store.localGame(for: game) { _ in }
        XCTAssertEqual(again.mediaURL, first.mediaURL)
        store.gameEnded(game)
        try write("other", "a.iso")
        let changed = try await store.localGame(for: game) { _ in }
        XCTAssertEqual(read(changed.mediaURL), "other")

        await store.finish()
        XCTAssertNotNil(read(changed.mediaURL), "never deleted under a running game")
        store.gameEnded(game)
        await store.finish()
        XCTAssertEqual(filesLeft(), [])
        XCTAssertTrue(store.isEmpty)
        XCTAssertEqual(read(game.mediaURL), "other")
    }

    func testFullDiskGivesUpOldCopiesThenSaysSo() async throws {
        try write("12345", "a.iso")
        try write("12345", "b.iso")
        try write("1234567890123", "c.iso")
        let store = store(free: LocalGameStoreImpl.reserve + 5)
        let first = try await store.localGame(for: game("a.iso")) { _ in }
        store.gameEnded(game("a.iso"))
        _ = try await store.localGame(for: game("b.iso")) { _ in }
        XCTAssertNotNil(read(first.mediaURL))
        do {
            _ = try await store.localGame(for: game("c.iso", title: "Big")) { _ in }
            XCTFail("does not fit")
        } catch {
            XCTAssertEqual(error as? LocalGameError, .noRoom(title: "Big", needed: 13, free: 10))
        }
    }

    // MARK: - Keeping copies

    /// No process has so high a number.
    private func earlierRun(_ number: Int32, _ retention: LocalGameRetention = .whileRoom) -> LocalGameStoreImpl {
        let run = store(processID: 99_999_990 + number)
        run.retention = retention
        return run
    }

    private func play(_ path: String, in store: LocalGameStoreImpl) async throws -> URL {
        let url = try await store.localGame(for: game(path)) { _ in }.mediaURL
        store.gameEnded(game(path))
        return url
    }

    func testKeptCopiesServeTheNextRun() async throws {
        try write("one", "a.iso")
        try write("two", "b.iso")
        let first = earlierRun(1)
        _ = try await play("a.iso", in: first)
        let lost = try await play("b.iso", in: first)
        await first.finish()
        XCTAssertEqual(filesLeft().filter { $0.hasSuffix(".iso") }.count, 2)
        try fs.removeItem(at: lost)

        let next = earlierRun(2)
        next.takeOverLeftovers()
        let again = try await next.localGame(for: game("a.iso")) { _ in XCTFail("copied again") }
        XCTAssertEqual(read(again.mediaURL), "one")
        XCTAssertTrue(again.mediaURL.path.contains("99999992"), "in the folder of the run that uses it")
        XCTAssertFalse(filesLeft().contains { $0.hasPrefix("99999991") })
        next.gameEnded(game("a.iso"))
        let second = try await play("b.iso", in: next)
        XCTAssertEqual(read(second), "two", "copied anew once files are missing")

        next.retention = .untilQuit
        await next.finish()
        XCTAssertEqual(filesLeft(), [])
    }

    func testTheNextRunDropsCopiesNoLongerKept() async throws {
        try write("one", "a.iso")
        let first = earlierRun(1)
        _ = try await play("a.iso", in: first)
        await first.finish()
        let next = store()
        next.takeOverLeftovers()
        await next.finish()
        XCTAssertEqual(filesLeft(), [])
    }

    func testTheLimitDropsTheCopiesPlayedLongestAgo() async throws {
        for name in ["a.iso", "b.iso", "c.iso"] { try write("12345", name) }
        let store = LocalGameStoreImpl(
            root: local, recovered: recovered, disk: fs, clock: DateClockImpl(), processID: 1, isRemote: { _ in true }, freeSpace: { _ in 1 << 40 },
            limit: { $0 == .upTo25GB ? 10 : $0 == .upTo50GB ? 5 : nil }
        )
        store.retention = .upTo25GB
        let a = try await play("a.iso", in: store)
        let b = try await play("b.iso", in: store)
        _ = try await play("a.iso", in: store)
        let c = try await play("c.iso", in: store)
        XCTAssertNotNil(read(a), "played again since")
        XCTAssertNil(read(b))
        XCTAssertNotNil(read(c))

        _ = try await store.localGame(for: game("a.iso")) { _ in }
        store.retention = .upTo50GB
        await store.finish()
        XCTAssertNotNil(read(a), "never the one being played")
        XCTAssertNil(read(c), "a smaller limit counts at once")
    }

    // MARK: - Saves

    func testSavesInTheGameFolderReturnToTheDrive() async throws {
        try write("game", "g/GAME.EXE")
        try write("old", "g/SAVE.DAT")
        let store = store()
        let copied = try await store.localGame(for: game("g")) { _ in }.mediaURL
        try fs.writeData(Data("newer".utf8), to: copied.appendingPathComponent("SAVE.DAT"), options: [])
        try fs.writeData(Data("2".utf8), to: copied.appendingPathComponent("SAVE2.DAT"), options: [])
        store.gameEnded(game("g"))
        let again = try await store.localGame(for: game("g")) { _ in }.mediaURL
        XCTAssertEqual(read(share.appendingPathComponent("g/SAVE.DAT")), "newer")
        XCTAssertEqual(read(share.appendingPathComponent("g/SAVE2.DAT")), "2")
        XCTAssertEqual(again, copied, "a save is no reason to copy the whole game again")
    }

    func testSavesThatCannotReturnAreKept() async throws {
        try write("old", "g/SAVE.DAT")
        let store = store()
        var folders: [URL] = []
        store.onRecovered = { folders.append($0) }
        let copied = try await store.localGame(for: game("g")) { _ in }.mediaURL
        try fs.writeData(Data("mine".utf8), to: copied.appendingPathComponent("SAVE.DAT"), options: [])
        try write("theirs!", "g/SAVE.DAT")
        store.gameEnded(game("g"))
        await store.finish()
        XCTAssertEqual(read(share.appendingPathComponent("g/SAVE.DAT")), "theirs!")
        XCTAssertEqual(read(recovered.appendingPathComponent("Game/g/SAVE.DAT")), "mine")
        XCTAssertEqual(folders, [recovered])
        XCTAssertEqual(filesLeft(), [])
    }

    func testNextStartFinishesWhatACrashLeft() async throws {
        try write("old", "g/SAVE.DAT")
        // No process has so high a number.
        let crashed = store(processID: 99_999_999)
        let copied = try await crashed.localGame(for: game("g")) { _ in }.mediaURL
        try fs.writeData(Data("newer".utf8), to: copied.appendingPathComponent("SAVE.DAT"), options: [])
        let running = store(processID: ProcessInfo.processInfo.processIdentifier)
        try write("x", "a.iso")
        _ = try await running.localGame(for: game("a.iso")) { _ in }

        let next = store()
        next.takeOverLeftovers()
        await next.finish()
        XCTAssertEqual(read(share.appendingPathComponent("g/SAVE.DAT")), "newer")
        XCTAssertFalse(filesLeft().contains { $0.hasPrefix("99999999") })
        XCTAssertTrue(filesLeft().contains { $0.hasSuffix("a.iso") }, "another running OmniEmu keeps its copies")
    }

    func testCancelledCopyLeavesNothing() async throws {
        try fs.writeData(Data(count: 64 << 20), to: share.appendingPathComponent("a.iso"), options: [])
        let store = store()
        let game = game("a.iso")
        let task = Task { try await store.localGame(for: game) { _ in } }
        task.cancel()
        let result = await task.result
        XCTAssertThrowsError(try result.get()) { XCTAssertTrue($0 is CancellationError) }
        await store.finish()
        XCTAssertEqual(filesLeft(), [])
    }

    // MARK: - Settings

    func testPlatformsKeepTheChoice() throws {
        let old = try JSONDecoder().decode(PlatformConfig.self, from: Data(#"{"key":"psx"}"#.utf8))
        XCTAssertFalse(old.copiesRemoteGames)
        let on = PlatformConfig(key: "psx", copiesRemoteGames: true)
        XCTAssertEqual(try JSONDecoder().decode(PlatformConfig.self, from: JSONEncoder().encode(on)), on)
        XCTAssertTrue(PreferencesModel.normalizedPlatform(on).copiesRemoteGames)
    }

    func testTheGlobalChoiceIsStoredAndCoversEveryPlatform() throws {
        XCTAssertEqual(try JSONDecoder().decode(LocalGameSettings.self, from: Data("{}".utf8)), LocalGameSettings())
        let newer = Data(#"{"copiesAll":true,"retention":"forever"}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(LocalGameSettings.self, from: newer), LocalGameSettings(copiesAll: true))
        var config = AppConfig(
            emulators: [], disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false, thumbnailSystems: [:],
            recoil: nil, sindenBorder: nil, paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        config.platforms = [PlatformConfig(key: "psx")]
        XCTAssertFalse(config.copiesRemoteGame(ofConsole: "psx", own: nil))
        config.localGames.copiesAll = true
        XCTAssertTrue(config.copiesRemoteGame(ofConsole: "psx", own: nil))
        XCTAssertFalse(config.copiesRemoteGame(ofConsole: "psx", own: false), "Get Info still can")
    }

    // MARK: - Folders with clutter

    func testAFolderWithClutterIsPlayedThroughLinks() async throws {
        for name in ["g/PS3_GAME/EBOOT.BIN", "g/PS3_GAME/._EBOOT.BIN", "g/a/b/level.lua", "g/a/b/._level.lua"] { try write(name, name) }
        let tidy = TidyGameFolderImpl(disk: fs)
        let original = game("g")
        let played = try await tidy.localGame(for: original) { _ in }
        XCTAssertNotEqual(played.mediaURL, original.mediaURL)
        XCTAssertEqual(played.mediaURL.lastPathComponent, "g")
        XCTAssertEqual(read(played.mediaURL.appendingPathComponent("a/b/level.lua")), "g/a/b/level.lua")
        XCTAssertFalse(fs.fileExists(atPath: played.mediaURL.appendingPathComponent("a/b/._level.lua").path))
        tidy.gameEnded(original)
        for _ in 0 ..< 200 where fs.fileExists(atPath: played.mediaURL.path) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(fs.fileExists(atPath: played.mediaURL.path))
        XCTAssertEqual(read(share.appendingPathComponent("g/a/b/level.lua")), "g/a/b/level.lua", "only the links go")
        XCTAssertTrue(fs.fileExists(atPath: share.appendingPathComponent("g/a/b/._level.lua").path))
    }

    func testACleanFolderOrAFileIsPlayedFromWhereItIs() async throws {
        try write("x", "g/PS3_GAME/EBOOT.BIN")
        try write("x", "a.iso")
        let tidy = TidyGameFolderImpl(disk: fs)
        for name in ["g", "a.iso"] {
            let played = try await tidy.localGame(for: game(name)) { _ in }
            XCTAssertEqual(played.mediaURL, game(name).mediaURL)
        }
    }
}
