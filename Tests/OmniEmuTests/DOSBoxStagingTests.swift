import XCTest
@testable import OmniEmu

// MARK: - Program choice

final class DOSProgramPickerTests: XCTestCase {
    private func plan(_ files: [String], root: [String] = [], game: String) -> DOSLaunchPlan {
        DOSProgramPicker.plan(
            for: DOSGameListing(root: root, files: files.map { $0.split(separator: "/").map(String.init) }),
            gameName: game
        )
    }

    func testLauncherBatchNamedLikeTheGameWins() {
        let result = plan([
            "DUKE3D.BAT",
            "DUKE3D/DUKE3D.EXE",
            "DUKE3D/SETUP.EXE",
            "DUKE3D/SETMAIN.EXE",
            "DUKE3D/DN3DHELP.EXE",
            "DUKE3D/COMMIT.EXE",
        ], game: "DUKE3D")

        XCTAssertEqual(result.program, .run(["DUKE3D.BAT"]))
    }

    func testWrapperFolderPrefixesTheProgramPath() {
        let result = plan([
            "GTA.BAT",
            "FHELPME.DOC",
            "GTADOS/DEMO8.EXE",
            "GTADOS/DOS4GW.EXE",
            "GTADOS/DINO.BAT",
            "GTADOS/K.EXE",
        ], root: ["GTA8"], game: "gta8")

        XCTAssertEqual(result.program, .run(["GTA8", "GTA.BAT"]))
    }

    func testInstallOnlyArchiveRunsItsInstaller() {
        let result = plan(["INSTALL.BAT", "DEICE.EXE", "DOOMS_19.DAT", "DOOMS_19.1", "DOOMS_19.2"], game: "doom19s")

        XCTAssertEqual(result.program, .install(["INSTALL.BAT"]))
    }

    func testInstalledGameOutranksTheInstallerLeftBesideIt() {
        let result = plan([
            "INSTALL.BAT",
            "DEICE.EXE",
            "DOOMS/DOOM.EXE",
            "DOOMS/SETUP.EXE",
            "DOOMS/DOOM1.WAD",
        ], game: "doom19s")

        XCTAssertEqual(result.program, .run(["DOOMS", "DOOM.EXE"]))
    }

    func testUnnamedBatchDoesNotBeatAnInstaller() {
        let before = plan(["INSTALL.EXE", "SC2VESA.BAT", "UNIVBE.EXE", "BOOTDISK.EXE", "INFO.EXE"], game: "SimCity2000DOS")
        XCTAssertEqual(before.program, .install(["INSTALL.EXE"]))

        // The installer made C:\SC2000; the exe named like its folder wins.
        let after = plan(["INSTALL.EXE", "SC2VESA.BAT", "UNIVBE.EXE", "SC2000/SC2000.EXE", "SC2000/SC2000.BAT"], game: "SimCity2000DOS")
        XCTAssertEqual(after.program, .prompt, "two programs named like the folder tie")

        let single = plan(["INSTALL.EXE", "SC2VESA.BAT", "SC2000/SC2000.EXE"], game: "SimCity2000DOS")
        XCTAssertEqual(single.program, .run(["SC2000", "SC2000.EXE"]))
    }

    func testPrefixedGameNameStillNamesItsProgram() {
        let result = plan(["CWSDPMI.EXE", "PDIPX.COM", "Q95.BAT", "QLAUNCH.EXE", "QUAKE.EXE", "ID1/CONFIG.CFG"], game: "DOSBOX_QUAKE")

        XCTAssertEqual(result.program, .run(["QUAKE.EXE"]))
    }

    func testLoneProgramRunsEvenWhenUnnamed() {
        XCTAssertEqual(plan(["KEEN.EXE", "README.TXT"], game: "commander").program, .run(["KEEN.EXE"]))
    }

    func testTiedProgramsLeaveThePrompt() {
        XCTAssertEqual(plan(["ONE.EXE", "TWO.EXE"], game: "game").program, .prompt)
    }

    func testCDImageMountsAndPrefersTheCue() {
        let isoOnly = plan(["StarWarsXWing.iso"], game: "StarWarsXWing")
        XCTAssertEqual(isoOnly.program, .prompt)
        XCTAssertEqual(isoOnly.cdImage, ["StarWarsXWing.iso"])

        let both = plan(["CD/GAME.ISO", "CD/GAME.CUE", "GAME.EXE"], game: "game")
        XCTAssertEqual(both.cdImage, ["CD", "GAME.CUE"])
        XCTAssertEqual(both.program, .run(["GAME.EXE"]))
    }
}

// MARK: - Drive listing

final class DOSGameTreeTests: XCTestCase {
    func testListsFromInsideALoneWrapperFolder() {
        let fs = FakeFS()
        fs.addDir("/c")
        fs.addDir("/c/GTA8")
        fs.addDir("/c/GTA8/GTADOS")
        fs.addDir("/c/__MACOSX")
        fs.addFile("/c/__MACOSX/._GTA8")
        fs.addFile("/c/GTA8/GTA.BAT")
        fs.addFile("/c/GTA8/GTADOS/K.EXE")

        let listing = DOSGameTree.listing(of: URL(fileURLWithPath: "/c"), fs: fs)

        XCTAssertEqual(listing.root, ["GTA8"])
        XCTAssertEqual(listing.files, [["GTA.BAT"], ["GTADOS", "K.EXE"]])
    }

    func testGameFolderNeedsAProgram() {
        let fs = FakeFS()
        fs.addDir("/games/Keen")
        fs.addFile("/games/Keen/KEEN.EXE")
        fs.addDir("/games/Docs")
        fs.addFile("/games/Docs/MANUAL.TXT")

        XCTAssertTrue(DOSGameTree.isGameFolder(URL(fileURLWithPath: "/games/Keen"), fs: fs))
        XCTAssertFalse(DOSGameTree.isGameFolder(URL(fileURLWithPath: "/games/Docs"), fs: fs))
    }
}

// MARK: - Command line

final class DOSBoxCommandLineTests: XCTestCase {
    private let drive = URL(fileURLWithPath: "/support/dos/gta8", isDirectory: true)

    func testRunsABatchFromItsFolderAndExits() {
        let args = DOSBoxCommandLine.arguments(driveRoot: drive, plan: DOSLaunchPlan(program: .run(["GTA8", "GTA.BAT"])))

        XCTAssertEqual(args, [
            "-c", "mount c \"/support/dos/gta8\"",
            "-c", "c:",
            "-c", "cd \\GTA8",
            "-c", "call GTA.BAT",
            "--exit",
        ])
    }

    func testRunsAnExecutableInTheRootWithoutCD() {
        let args = DOSBoxCommandLine.arguments(driveRoot: drive, plan: DOSLaunchPlan(program: .install(["INSTALL.EXE"])))

        XCTAssertEqual(args, ["-c", "mount c \"/support/dos/gta8\"", "-c", "c:", "-c", "INSTALL.EXE", "--exit"])
    }

    func testPromptMountsTheCDAndStaysOpen() {
        let args = DOSBoxCommandLine.arguments(driveRoot: drive, plan: DOSLaunchPlan(program: .prompt, cdImage: ["XWING.ISO"]))

        XCTAssertEqual(args, [
            "-c", "mount c \"/support/dos/gta8\"",
            "-c", "imgmount d \"/support/dos/gta8/XWING.ISO\" -t cdrom",
            "-c", "c:",
        ])
    }
}

// MARK: - Workspace

final class DOSGameWorkspaceTests: XCTestCase {
    private final class RecordingExtractor: ArchiveExtracting, @unchecked Sendable {
        let fs: FakeFS
        var extracted: [(URL, URL)] = []
        init(fs: FakeFS) { self.fs = fs }

        func extract(_ archive: URL, to destination: URL) throws {
            extracted.append((archive, destination))
            fs.addDir(destination.path)
        }
    }

    func testFoldersAreTheirOwnDriveAndArchivesUnpackOnce() {
        let fs = FakeFS()
        let extractor = RecordingExtractor(fs: fs)
        let workspace = DOSGameWorkspaceImpl(directory: URL(fileURLWithPath: "/support/dos", isDirectory: true), fs: fs, extractor: extractor)
        let folder = URL(fileURLWithPath: "/games/Keen", isDirectory: true)
        let zip = URL(fileURLWithPath: "/games/doom19s.zip")

        XCTAssertEqual(workspace.driveRoot(for: folder), folder)
        workspace.prepare(folder)
        XCTAssertTrue(extractor.extracted.isEmpty)

        XCTAssertEqual(workspace.driveRoot(for: zip).path, "/support/dos/doom19s")
        workspace.prepare(zip)
        workspace.prepare(zip)
        XCTAssertEqual(extractor.extracted.count, 1, "an unpacked drive is kept, with what the game wrote to it")
        XCTAssertEqual(extractor.extracted.first?.1.path, "/support/dos/doom19s")
    }
}

// MARK: - Provider and registration

@MainActor
final class DOSBoxStagingProviderTests: XCTestCase {
    private final class StubScanner: MediaScanning {
        func scan(directories: [MediaDirectoryConfig], extensions: Set<String>, label: String, directoryKind: String, subfolders: SubfolderScan) -> [ScannedMedia] {
            [ScannedMedia(directory: MediaDirectoryConfig(path: "/games"), url: URL(fileURLWithPath: "/games/doom19s.zip"))]
        }

        func scanFolders(directories: [MediaDirectoryConfig], label: String, subfolders: SubfolderScan, isGame: (URL) -> Bool) -> [ScannedMedia] {
            [ScannedMedia(directory: MediaDirectoryConfig(path: "/games"), url: URL(fileURLWithPath: "/games/Keen", isDirectory: true))]
        }
    }

    func testListsArchivesAndFoldersAsDOSGames() async {
        let provider = DOSBoxStagingProvider(
            config: EmulatorConfig(id: BackendID.dosboxStaging, displayName: "DOSBox Staging", executable: "/fake/dosbox"),
            workspace: DOSGameWorkspaceImpl(directory: URL(fileURLWithPath: "/support/dos"), fs: FakeFS(), extractor: UnreadableArchives()),
            scanner: DOSGameScannerImpl(
                label: "test", mediaScanner: StubScanner(), fs: FakeFS(), catalogs: FakeDOSGameCatalogs(),
                identifier: DOSGameScannerImpl.Identifier(reader: StubDOSEvidenceReader([:]), attributes: StubDOSAttributes(), cache: FakeDOSIdentificationCache())
            ),
            fs: FakeFS(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )

        let games = await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }

        XCTAssertEqual(games.map(\.shortName), ["doom19s", "Keen"])
        for game in games {
            XCTAssertEqual(game.systemKey, "dosbox-staging:dos")
            XCTAssertEqual(game.consoleKey, DOSGameScannerImpl.console.key)
            XCTAssertEqual(game.consoleTitle, "MS-DOS")
            XCTAssertFalse(game.isLightGun)
        }
    }

    func testTitlesDropThePackPrefix() {
        XCTAssertEqual(DOSGameScannerImpl.title(for: "DOSBOX_QUAKE"), DiscNaming.prettify("QUAKE"))
        XCTAssertEqual(DOSGameScannerImpl.title(for: "doom19s"), DiscNaming.prettify("doom19s"))
        XCTAssertEqual(DOSGameScannerImpl.title(for: "DOSBOX_"), DiscNaming.prettify("DOSBOX_"))
    }

    func testImportsZipsAndFolders() {
        XCTAssertTrue(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/d/doom.zip"), isDirectory: false, emulatorID: BackendID.dosboxStaging))
        XCTAssertTrue(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/d/Keen"), isDirectory: true, emulatorID: BackendID.dosboxStaging))
        XCTAssertFalse(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/d/doom.iso"), isDirectory: false, emulatorID: BackendID.dosboxStaging))
    }

    func testDOSConsoleKnowsItsThumbnailDirectory() {
        XCTAssertEqual(ConsoleCatalog.directoryName(forConsoleKey: "dos"), "DOS")
        XCTAssertEqual(
            EmulatorBackend.dosboxStaging.consoles,
            [DOSGameScannerImpl.console]
        )
    }
}
