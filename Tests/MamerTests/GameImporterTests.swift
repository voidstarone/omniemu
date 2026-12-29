import XCTest
@testable import mamer

/// Copying dropped games into a console's folder.
final class GameImporterTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let folder = URL(fileURLWithPath: "/store/PlayStation/games", isDirectory: true)

    override func setUpWithError() throws {
        for path in ["/drop", "/store"] {
            try fs.createDirectory(at: URL(fileURLWithPath: path, isDirectory: true), withIntermediateDirectories: true)
        }
    }

    private func game(_ path: String, isFolder: Bool = false, setFolders: [String] = []) throws -> DroppedGame {
        let url = URL(fileURLWithPath: path, isDirectory: isFolder)
        return DroppedGame(
            url: url, files: try GameFileSet(game: url, folderNames: setFolders, on: fs), isFolder: isFolder, detected: .certain("psx")
        )
    }

    private func store(
        _ game: DroppedGame, keepsName: Bool = false, fileType: String? = nil, known: [URL] = [], free: Int64 = 1 << 40,
        progress: @Sendable (LocalCopyProgress) -> Void = { _ in }
    ) throws -> GameImportOutcome {
        try GameImporterImpl(disk: fs, freeSpace: { _ in free }, isRemote: { _ in false })
            .copy(game, as: GameImportJob(folder: folder, keepsName: keepsName, fileType: fileType), known: known, progress: progress)
    }

    private func stored(_ name: String) -> URL { folder.appendingPathComponent(name, isDirectory: false) }

    func testCopiesOneFileAndLeavesTheOriginal() throws {
        fs.write("/drop/Ico.iso", "ico")
        XCTAssertEqual(try store(game("/drop/Ico.iso")), .stored(stored("Ico.iso")))
        XCTAssertEqual(fs.paths(below: folder), ["Ico.iso"], "no trace of the copying")
        XCTAssertEqual(fs.string(atPath: "/drop/Ico.iso"), "ico")
        XCTAssertEqual(try store(game("/drop/Ico.iso")), .alreadyThere(stored("Ico.iso")))
        XCTAssertEqual(fs.paths(below: folder), ["Ico.iso"])
    }

    func testFilesOfOneGameStayTogether() throws {
        fs.write("/drop/A.cue", "FILE \"A.bin\" BINARY\nFILE \"A (Track 2).bin\" BINARY")
        fs.write("/drop/A.bin", "one")
        fs.write("/drop/A (Track 2).bin", "two")
        fs.write("/drop/A.sbi", "sbi")
        XCTAssertEqual(try store(game("/drop/A.cue")), .stored(stored("A/A.cue")))
        XCTAssertEqual(fs.paths(below: folder), ["A", "A/A (Track 2).bin", "A/A.bin", "A/A.cue", "A/A.sbi"])
        XCTAssertEqual(try store(game("/drop/A.cue")), .alreadyThere(stored("A/A.cue")))
    }

    func testAnotherGameByTheSameNameGetsANumber() throws {
        fs.write("/drop/Ico.iso", "ico")
        _ = try store(game("/drop/Ico.iso"))
        fs.write("/drop/Ico.iso", "other")
        XCTAssertEqual(try store(game("/drop/Ico.iso")), .stored(stored("Ico 2.iso")))
        XCTAssertEqual(try store(game("/drop/Ico.iso")), .alreadyThere(stored("Ico 2.iso")))
        XCTAssertEqual(fs.string(atPath: stored("Ico.iso").path), "ico", "never written over")

        // The tracks keep the names the cue sheet has for them.
        fs.write("/drop/A.cue", "FILE \"A.bin\" BINARY")
        fs.write("/drop/A.bin", "one")
        _ = try store(game("/drop/A.cue"))
        fs.write("/drop/A.bin", "two")
        fs.write("/drop/A.sbi", "sbi")
        XCTAssertEqual(try store(game("/drop/A.cue")), .stored(stored("A 2/A 2.cue")))
        XCTAssertEqual(fs.paths(below: stored("A 2")), ["A 2.cue", "A 2.sbi", "A.bin"])
    }

    func testSetsKeepTheirNamesAndDisks() throws {
        fs.write("/drop/kinst.zip", "set")
        fs.addDir("/drop/kinst")
        fs.write("/drop/kinst/kinst.chd", "disk")
        XCTAssertEqual(try store(game("/drop/kinst.zip", setFolders: ["kinst"]), keepsName: true), .stored(stored("kinst.zip")))
        XCTAssertEqual(fs.paths(below: folder), ["kinst", "kinst.zip", "kinst/kinst.chd"])
        fs.write("/drop/kinst.zip", "another version")
        XCTAssertThrowsError(try store(game("/drop/kinst.zip", setFolders: ["kinst"]), keepsName: true)) {
            XCTAssertEqual($0 as? GameImportError, .nameTaken("kinst.zip"))
        }
        XCTAssertEqual(fs.string(atPath: stored("kinst.zip").path), "set")
    }

    func testGameFoldersAreCopiedWhole() throws {
        for path in ["/drop/Keen", "/drop/Keen/SAVES", "/drop/Keen/DATA"] { fs.addDir(path) }
        fs.write("/drop/Keen/KEEN.EXE", "x")
        fs.write("/drop/Keen/DATA/A", "a")
        XCTAssertEqual(try store(game("/drop/Keen", isFolder: true)).url.path, "/store/PlayStation/games/Keen")
        XCTAssertEqual(fs.paths(below: folder), ["Keen", "Keen/DATA", "Keen/DATA/A", "Keen/KEEN.EXE", "Keen/SAVES"])
        fs.write("/drop/Keen/KEEN.EXE", "y")
        XCTAssertEqual(try store(game("/drop/Keen", isFolder: true)).url.path, "/store/PlayStation/games/Keen 2")
    }

    func testAWrongFileTypeIsPutRight() throws {
        fs.write("/drop/Sonic.bin", "sega")
        XCTAssertEqual(try store(game("/drop/Sonic.bin"), fileType: "md"), .stored(stored("Sonic.md")))
        XCTAssertEqual(try store(game("/drop/Sonic.bin"), fileType: "md"), .alreadyThere(stored("Sonic.md")))
    }

    func testAGameInAnotherFolderOfTheLibraryIsNotCopiedAgain() throws {
        fs.write("/drop/Ico.iso", "ico")
        fs.addDir("/share")
        fs.write("/share/Ico.iso", "ico")
        let known = URL(fileURLWithPath: "/share/Ico.iso")
        XCTAssertEqual(try store(game("/drop/Ico.iso"), known: [known]), .alreadyThere(known))
        XCTAssertEqual(try store(game("/share/Ico.iso"), known: [known]), .alreadyThere(known))
        fs.write("/share/Ico.iso", "icy")
        XCTAssertEqual(try store(game("/drop/Ico.iso"), known: [known]), .stored(stored("Ico.iso")))
    }

    func testTooLittleSpaceCopiesNothing() throws {
        fs.write("/drop/Ico.iso", "ico")
        XCTAssertThrowsError(try store(game("/drop/Ico.iso"), free: GameImporterImpl.reserve)) {
            XCTAssertEqual($0 as? GameImportError, .notEnoughSpace(needed: 3, free: GameImporterImpl.reserve))
        }
        XCTAssertEqual(fs.paths(below: folder), [])
    }

    func testAFailureMidwayLeavesNothing() throws {
        fs.write("/drop/A.cue", "FILE \"A.bin\" BINARY")
        fs.write("/drop/A.bin", "one")
        let game = try game("/drop/A.cue")
        try fs.removeItem(at: URL(fileURLWithPath: "/drop/A.bin"))
        XCTAssertThrowsError(try store(game))
        XCTAssertEqual(fs.paths(below: folder), [])
    }

    func testCancellingLeavesNothing() async throws {
        try fs.writeData(Data(count: 9 << 20), to: URL(fileURLWithPath: "/drop/Ico.iso"), options: [])
        let game = try game("/drop/Ico.iso"), fs = fs, folder = folder
        let copying = Task.detached {
            try GameImporterImpl(disk: fs, freeSpace: { _ in 1 << 40 }, isRemote: { _ in false }).copy(
                game, as: GameImportJob(folder: folder, keepsName: false, fileType: nil), known: [],
                progress: { _ in withUnsafeCurrentTask { $0?.cancel() } }
            )
        }
        do {
            _ = try await copying.value
            XCTFail("was cancelled")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(fs.paths(below: folder), [])
    }

    func testLeftoversOfACrashGoAndAreNeverListed() throws {
        let left = folder.appendingPathComponent(GameImporterImpl.stagingPrefix + "x", isDirectory: true)
        try fs.createDirectory(at: left, withIntermediateDirectories: true)
        try fs.writeData(Data(), to: left.appendingPathComponent("Half.iso", isDirectory: false), options: [])
        let listed = MediaScannerImpl(fs: fs).scan(
            directories: [MediaDirectoryConfig(path: folder.path)], extensions: ["iso"], label: "", directoryKind: "", subfolders: .oneLevel
        )
        XCTAssertEqual(listed, [])
        fs.write("/drop/Ico.iso", "ico")
        _ = try store(game("/drop/Ico.iso"))
        XCTAssertEqual(fs.paths(below: folder), ["Ico.iso"])
    }

    // MARK: - Where to

    private func destination(_ platform: PlatformConfig, remote: Set<String> = []) -> ImportDestination {
        ImportDestinationFinderImpl(files: fs, isRemote: { remote.contains($0.path) })
            .destination(for: platform, storage: ConsoleStorage(root: URL(fileURLWithPath: "/store", isDirectory: true)))
    }

    private func place(_ path: String, isDefault: Bool = false, isRemote: Bool = false) -> ImportFolder {
        ImportFolder(url: URL(fileURLWithPath: path, isDirectory: true), isDefault: isDefault, isRemote: isRemote)
    }

    func testDestinations() {
        for path in ["/mine", "/more", "/share"] { fs.addDir(path) }
        let own = place(folder.path, isDefault: true)
        func platform(_ folders: [String], _ usesDefault: Bool) -> PlatformConfig {
            PlatformConfig(key: "psx", gameDirectories: folders, usesDefaultFolder: usesDefault)
        }
        XCTAssertEqual(destination(platform(["/share"], true), remote: ["/share"]), .folder(own), "the default one while it is listed")
        XCTAssertEqual(destination(platform([], false)), .folder(own), "and again once all are gone")
        XCTAssertEqual(destination(platform(["/mine"], false)), .folder(place("/mine")))
        XCTAssertEqual(destination(platform(["/mine", "/more"], false)), .choice([place("/mine"), place("/more")]))
        XCTAssertEqual(
            destination(platform(["/share"], false), remote: ["/share"]), .choice([place("/share", isRemote: true)]),
            "a network drive only when the user says so"
        )
        XCTAssertEqual(
            destination(platform(["/Volumes/Gone"], false)), .unavailable([URL(fileURLWithPath: "/Volumes/Gone", isDirectory: true)]),
            "an offline share is still a folder: the default one does not come back"
        )
        XCTAssertEqual(destination(platform(["/Volumes/Gone", "/mine"], false)), .choice([place("/mine")]))
        XCTAssertEqual(
            destination(platform([], true), remote: ["/store"]), .choice([place(folder.path, isDefault: true, isRemote: true)])
        )
    }

    func testRunners() {
        func selection(_ ids: [String], picks: [String: String] = [:]) -> ConsoleEmulatorSelection {
            ConsoleEmulatorSelection(picks: picks, emulators: ids.map { EmulatorConfig(id: $0, displayName: $0, executable: "/x") })
        }
        XCTAssertEqual(selection([BackendID.duckStation, BackendID.libretro]).runner(for: "psx"), .emulator(id: BackendID.duckStation, picks: false))
        XCTAssertEqual(
            selection([BackendID.duckStation, BackendID.libretro], picks: ["psx": BackendID.libretro]).runner(for: "psx"),
            .emulator(id: BackendID.libretro, picks: false)
        )
        XCTAssertEqual(selection([BackendID.libretro]).runner(for: "n64"), .emulator(id: BackendID.libretro, picks: true))
        XCTAssertEqual(selection([BackendID.mame, BackendID.libretro]).runner(for: "n64"), .choice([BackendID.mame, BackendID.libretro]))
        XCTAssertEqual(selection([BackendID.retroArch]).runner(for: "psx"), .none)
        XCTAssertEqual(selection([]).runner(for: "psx"), .none)
    }
}
