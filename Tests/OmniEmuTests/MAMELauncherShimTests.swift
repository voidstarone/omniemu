import XCTest
@testable import OmniEmu

/// Captures launch arguments and lets tests fire termination.
@MainActor
private final class FakeProcessLauncher: ProcessLaunching {
    var isRunning = false
    var launchedPID: Int32? = 1234
    var lastArguments: [String] = []
    var lastEnvironment: [String: String]?
    private var onTermination: (@MainActor () -> Void)?
    var launchResult = true

    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        self.isRunning = true
        self.lastArguments = arguments
        self.lastEnvironment = environment
        self.onTermination = onTermination
        return launchResult
    }

    func terminate() {
        isRunning = false
        onTermination?()
    }
}

@MainActor
final class MAMELauncherShimTests: XCTestCase {
    private func game(_ shortName: String, mediaPath: String) -> GameDefinition {
        .fixture(shortName: shortName, mediaPath: mediaPath)
    }

    /// Seeds a rom zip in the in-memory filesystem; nothing touches disk,
    /// so the shim tests cannot collide across parallel or repeated runs.
    private func addMedia(_ fileName: String, to fs: FakeFS) -> URL {
        let media = URL(fileURLWithPath: "/roms/\(fileName)", isDirectory: false)
        fs.addDir("/roms")
        fs.write(media.path, "fake zip")
        return media
    }

    /// Where the launcher puts the set-named symlink for `shortName`.
    private func shimLink(_ shortName: String, in fs: FakeFS) -> URL {
        fs.temporaryDirectory
            .appendingPathComponent("OmniEmuLaunchShims", isDirectory: true)
            .appendingPathComponent("\(shortName).zip")
    }


    /// MAME starts the first copy it finds, wherever the listed one is.
    func testTheFolderOfTheChosenCopyIsSearchedFirst() {
        let arguments = MAMELauncher.arguments(
            game: .fixture(shortName: "pong", mediaPath: "/games/roms/pong.zip"), lightGuns: false, shimRomPath: nil,
            romPath: ["/Volumes/share/roms", "/games/roms/", "/other"], extraArgs: [], lightgunExtraArgs: [], ctrlrApplicable: { _ in false }
        )
        XCTAssertEqual(arguments, ["-rompath", "/games/roms/;/Volumes/share/roms;/other", "pong"])
    }

    func testBuildArgumentsPrependsShimBeforeConfiguredRomPaths() {
        let launcher = MAMELauncher(executable: "/usr/bin/mame", romPath: ["/roms", "/more/roms"], wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: FakeFS())
        let args = launcher.buildArguments(
            game: game("hotd", mediaPath: "/roms/hotd(1).zip"),
            lightGuns: false,
            shimRomPath: "/tmp/shims"
        )

        XCTAssertEqual(args.prefix(2), ["-rompath", "/tmp/shims;/roms;/more/roms"])
        XCTAssertTrue(args.contains("hotd"))
    }

    func testBuildArgumentsWithoutShimKeepsConfiguredRomPaths() {
        let launcher = MAMELauncher(executable: "/usr/bin/mame", romPath: ["/roms"], wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: FakeFS())
        let args = launcher.buildArguments(game: game("hotd", mediaPath: "/roms/hotd.zip"), lightGuns: false)

        XCTAssertEqual(args.prefix(2), ["-rompath", "/roms"])
    }

    func testGunLaunchPinsIohidLightgunProviderAndDeviceClass() {
        let launcher = MAMELauncher(
            executable: "/usr/bin/mame",
            lightgunExtraArgs: ["-lightgun"],
            ctrlrApplicable: { _ in true },
            wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: FakeFS()
        )
        let args = launcher.buildArguments(game: game("area51", mediaPath: "/roms/area51.zip"), lightGuns: true)

        XCTAssertTrue(args.contains("-lightgunprovider"))
        XCTAssertTrue(args.contains("iohid"))
        XCTAssertTrue(args.contains("-lightgun_device"))
        XCTAssertTrue(args.contains("lightgun"))
        XCTAssertTrue(args.contains("-ctrlr"))

        // A user-supplied provider in the configured args wins.
        let custom = MAMELauncher(
            executable: "/usr/bin/mame",
            extraArgs: ["-lightgunprovider", "sdl"],
            ctrlrApplicable: { _ in true },
            wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: FakeFS()
        )
        let customArgs = custom.buildArguments(game: game("area51", mediaPath: "/roms/area51.zip"), lightGuns: true)
        XCTAssertTrue(customArgs.contains("sdl"))
        XCTAssertFalse(customArgs.contains("iohid"))
    }

    func testNonGunLaunchKeepsStockProviders() {
        let launcher = MAMELauncher(
            executable: "/usr/bin/mame",
            ctrlrApplicable: { _ in true },
            wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: FakeFS()
        )
        let args = launcher.buildArguments(game: game("sf2", mediaPath: "/roms/sf2.zip"), lightGuns: false)
        XCTAssertFalse(args.contains("-lightgunprovider"))
        XCTAssertFalse(args.contains("-lightgun_device"))
    }

    func testMakeRomShimCreatesSetNamedSymlink() throws {
        let fs = FakeFS()
        let media = addMedia("hotd(1).zip", to: fs)

        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: fs)
        let shimDir = try XCTUnwrap(launcher.makeRomShim(for: game("hotd", mediaPath: media.path)))

        let link = URL(fileURLWithPath: shimDir, isDirectory: true).appendingPathComponent("hotd.zip")
        XCTAssertEqual(link.path, shimLink("hotd", in: fs).path)
        XCTAssertTrue(fs.fileExists(atPath: link.path))
        XCTAssertEqual(fs.destinationOfSymbolicLink(atPath: link.path)?.path, media.path)
    }

    func testMakeRomShimSkippedWhenFileNameMatchesSet() {
        let fs = FakeFS()
        let media = addMedia("hotd.zip", to: fs)

        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: fs)
        XCTAssertNil(launcher.makeRomShim(for: game("hotd", mediaPath: media.path)))
        XCTAssertFalse(fs.fileExists(atPath: shimLink("hotd", in: fs).path))
    }

    func testMakeRomShimSkippedWhenFileMissing() {
        let fs = FakeFS()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: FakeProcessLauncher(), inheritedEnvironment: [:], fileSystem: fs)
        XCTAssertNil(launcher.makeRomShim(for: game("hotd", mediaPath: "/nonexistent/hotd(1).zip")))
        XCTAssertFalse(fs.fileExists(atPath: shimLink("hotd", in: fs).path))
    }

    func testLaunchRemovesShimWhenProcessExits() {
        let fs = FakeFS()
        let media = addMedia("hotd(1).zip", to: fs)

        let processLauncher = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: processLauncher, inheritedEnvironment: [:], fileSystem: fs)
        let game = game("hotd", mediaPath: media.path)

        XCTAssertTrue(launcher.launch(game, lightGuns: false))
        let link = shimLink("hotd", in: fs)
        XCTAssertTrue(fs.fileExists(atPath: link.path))
        // The shim directory leads the rompath so MAME finds the set there.
        XCTAssertEqual(
            processLauncher.lastArguments.prefix(2),
            ["-rompath", link.deletingLastPathComponent().path]
        )

        processLauncher.terminate()

        XCTAssertFalse(fs.fileExists(atPath: link.path))
        XCTAssertTrue(fs.fileExists(atPath: media.path), "the user's rom file must be left alone")
        // The set-name argument is what MAME resolves through the shim.
        XCTAssertTrue(processLauncher.lastArguments.contains("hotd"))
    }

    func testCopiedSetBringsItsDisksAlong() {
        let fs = FakeFS()
        fs.write("/local/roms/kinst.zip", "fake zip")
        fs.addDir("/local/roms/kinst")
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", romPath: ["/roms"], wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)
        XCTAssertTrue(launcher.launch(game("kinst", mediaPath: "/local/roms/kinst.zip"), lightGuns: false))
        let folder = shimLink("kinst", in: fs).deletingLastPathComponent()
        let disks = folder.appendingPathComponent("kinst").path
        XCTAssertEqual(fs.destinationOfSymbolicLink(atPath: disks)?.path, "/local/roms/kinst")
        XCTAssertEqual(process.lastArguments.prefix(2), ["-rompath", "\(folder.path);/roms"])
        process.terminate()
        XCTAssertFalse(fs.fileExists(atPath: disks))
        XCTAssertTrue(fs.fileExists(atPath: "/local/roms/kinst"))
    }

    func testLaunchPassesGunCalibrationEnvToMAME() {
        let processLauncher = FakeProcessLauncher()
        let calibration = GunCalibrationConfig(xMin: 12, xMax: 4080, yMin: 568, yMax: 3070)
        let launcher = MAMELauncher(executable: "/usr/bin/mame", gunCalibration: [1: calibration], wiiRemotes: NoWiiRemotes(), processLauncher: processLauncher, inheritedEnvironment: [:], fileSystem: FakeFS())
        let game = game("area51", mediaPath: "/roms/area51.zip")

        XCTAssertTrue(launcher.launch(game, lightGuns: true))

        XCTAssertEqual(processLauncher.lastEnvironment?["MAMER_LIGHTGUN_XMIN_S1"], "12.0")
        XCTAssertEqual(processLauncher.lastEnvironment?["MAMER_LIGHTGUN_XMAX_S1"], "4080.0")
        XCTAssertEqual(processLauncher.lastEnvironment?["MAMER_LIGHTGUN_YMIN_S1"], "568.0")
        XCTAssertEqual(processLauncher.lastEnvironment?["MAMER_LIGHTGUN_YMAX_S1"], "3070.0")
    }

    func testLaunchWithoutCalibrationLeavesGunEnvUnset() {
        let processLauncher = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: processLauncher, inheritedEnvironment: [:], fileSystem: FakeFS())
        let game = game("area51", mediaPath: "/roms/area51.zip")

        XCTAssertTrue(launcher.launch(game, lightGuns: true))

        XCTAssertNil(processLauncher.lastEnvironment?["MAMER_LIGHTGUN_YMIN_S1"])
        XCTAssertEqual(processLauncher.lastEnvironment?["SDL_VIDEO_MAC_FULLSCREEN_SPACES"], "0")
    }

    /// A launch rejected because a game is running must not touch the
    /// running game's shim: the rejected game gets none, and the running
    /// game's shim is still the one removed when it exits.
    func testRejectedSecondLaunchLeavesRunningGamesShimAlone() {
        let fs = FakeFS()
        let first = addMedia("hotd(1).zip", to: fs)
        let second = addMedia("sf2(1).zip", to: fs)
        let processLauncher = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: processLauncher, inheritedEnvironment: [:], fileSystem: fs)

        XCTAssertTrue(launcher.launch(game("hotd", mediaPath: first.path), lightGuns: false))
        let firstLink = shimLink("hotd", in: fs)
        XCTAssertTrue(fs.fileExists(atPath: firstLink.path))

        XCTAssertFalse(launcher.launch(game("sf2", mediaPath: second.path), lightGuns: false))
        XCTAssertFalse(fs.fileExists(atPath: shimLink("sf2", in: fs).path), "a rejected launch makes no shim")
        XCTAssertTrue(fs.fileExists(atPath: firstLink.path))

        processLauncher.terminate()

        XCTAssertFalse(fs.fileExists(atPath: firstLink.path), "the running game's shim is the one cleaned up")
    }

    // MARK: - Coins

    private func arcadeGame(_ shortName: String = "galaga") -> GameDefinition {
        .fixture(shortName: shortName, consoleKey: MAMELauncher.arcadeConsoleKey)
    }

    private func coinScriptPath(in fs: FakeFS) -> String {
        fs.temporaryDirectory
            .appendingPathComponent(MAMESessionScript.directoryName, isDirectory: true)
            .appendingPathComponent(MAMESessionScript.fileName).path
    }

    func testLaunchWithCreditsPassesTheCoinScript() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)

        XCTAssertTrue(launcher.launch(arcadeGame(), lightGuns: false, credits: 3))

        let path = coinScriptPath(in: fs)
        let index = process.lastArguments.firstIndex(of: "-autoboot_script")
        XCTAssertEqual(index.map { process.lastArguments[$0 + 1] }, path)
        XCTAssertEqual(fs.string(atPath: path), MAMECoinScript.contents(credits: 3))
    }

    func testCoinScriptIsRemovedWhenTheGameExits() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)
        launcher.launch(arcadeGame(), lightGuns: false, credits: 2)
        XCTAssertTrue(fs.fileExists(atPath: coinScriptPath(in: fs)))

        launcher.terminate()

        XCTAssertFalse(fs.fileExists(atPath: coinScriptPath(in: fs)))
    }

    func testLaunchWithoutCreditsPassesNoCoinScript() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)

        launcher.launch(arcadeGame(), lightGuns: false)

        XCTAssertFalse(process.lastArguments.contains("-autoboot_script"))
        XCTAssertFalse(fs.fileExists(atPath: coinScriptPath(in: fs)))
    }

    func testCreditsFromAnEarlierLaunchDoNotCarryOver() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)
        launcher.launch(arcadeGame(), lightGuns: false, credits: 2)
        launcher.terminate()

        launcher.launch(arcadeGame(), lightGuns: false)

        XCTAssertFalse(process.lastArguments.contains("-autoboot_script"))
    }

    func testOnlyArcadeGamesAcceptCoins() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:], fileSystem: fs)
        let console = GameDefinition.fixture(shortName: "sonic", consoleKey: "megadriv")

        XCTAssertTrue(launcher.acceptsCoins(for: arcadeGame()))
        XCTAssertFalse(launcher.acceptsCoins(for: console))

        launcher.launch(console, lightGuns: false, credits: 5)
        XCTAssertFalse(process.lastArguments.contains("-autoboot_script"))
    }

    func testUserAutobootScriptWinsOverTheCoinScript() {
        let fs = FakeFS()
        let process = FakeProcessLauncher()
        let launcher = MAMELauncher(
            executable: "/usr/bin/mame",
            extraArgs: ["-autoboot_script", "/user/own.lua"],
            wiiRemotes: NoWiiRemotes(), processLauncher: process, inheritedEnvironment: [:],
            fileSystem: fs
        )

        launcher.launch(arcadeGame(), lightGuns: false, credits: 1)

        XCTAssertEqual(process.lastArguments.filter { $0 == "-autoboot_script" }.count, 1)
        XCTAssertTrue(process.lastArguments.contains("/user/own.lua"))
    }
}
