import XCTest
@testable import OmniEmu

final class MAMELauncherArgumentsTests: XCTestCase {
    @MainActor
    func testLightgunArgsAppendOnlyForLightgunLaunches() {
        let launcher = MAMELauncher(
            executable: "/tmp/mame",
            extraArgs: ["-artwork_crop"],
            lightgunExtraArgs: ["-lightgun"],
            romPath: ["/tmp/roms"],
            ctrlrApplicable: { _ in true },
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:],
            fileSystem: FakeFS()
        )
        let game = GameDefinition.orphan(emulatorID: "mame", mediaURL: URL(fileURLWithPath: "/tmp/roms/opwolf.zip"))

        let gunArgs = launcher.buildArguments(game: game, lightGuns: true)
        XCTAssertEqual(gunArgs, [
            "-rompath", "/tmp/roms",
            "opwolf", "-artwork_crop",
            "-lightgun",
            "-lightgunprovider", "iohid",
            "-lightgun_device", "lightgun",
            "-ctrlr", MAMECtrlrConfig.ctrlrName,
        ])

        // The light-gun extra args stay tied to the lightGuns flag, but the
        // ctrlr decision is the mapping system's, not the flag's.
        let plainArgs = launcher.buildArguments(game: game, lightGuns: false)
        XCTAssertFalse(plainArgs.contains("-lightgun"))
        XCTAssertTrue(plainArgs.contains("-ctrlr"))

        // A launcher without the mapping system never passes the ctrlr.
        let unmapped = MAMELauncher(
            executable: "/tmp/mame",
            extraArgs: [],
            lightgunExtraArgs: ["-lightgun"],
            romPath: [],
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:],
            fileSystem: FakeFS()
        )
        XCTAssertFalse(unmapped.buildArguments(game: game, lightGuns: true).contains("-ctrlr"))
    }

    @MainActor
    func testUserCtrlrArgumentWinsOverMappedCtrlr() {
        let launcher = MAMELauncher(
            executable: "/tmp/mame",
            extraArgs: [],
            lightgunExtraArgs: ["-lightgun", "-ctrlr", "my-custom"],
            romPath: [],
            ctrlrApplicable: { _ in true },
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:],
            fileSystem: FakeFS()
        )
        let game = GameDefinition.orphan(emulatorID: "mame", mediaURL: URL(fileURLWithPath: "/tmp/opwolf.zip"))

        let args = launcher.buildArguments(game: game, lightGuns: true)
        XCTAssertEqual(args, [
            "opwolf", "-lightgun", "-ctrlr", "my-custom",
            "-lightgunprovider", "iohid", "-lightgun_device", "lightgun",
        ])
        XCTAssertFalse(args.contains(MAMECtrlrConfig.ctrlrName))
    }
}
