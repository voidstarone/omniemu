import XCTest
@testable import mamer

final class MAMELauncherArgumentsTests: XCTestCase {
    @MainActor
    func testLightgunArgsAppendOnlyForLightgunLaunches() {
        let launcher = MAMELauncher(
            executable: "/tmp/mame",
            extraArgs: ["-artwork_crop"],
            lightgunExtraArgs: ["-lightgun"],
            romPath: ["/tmp/roms"]
        )
        let game = GameDefinition.orphan(emulatorID: "mame", mediaURL: URL(fileURLWithPath: "/tmp/roms/opwolf.zip"))

        let gunArgs = launcher.buildArguments(game: game, lightGuns: true)
        XCTAssertEqual(gunArgs, [
            "-rompath", "/tmp/roms",
            "opwolf", "-artwork_crop",
            "-lightgun",
            "-ctrlr", MAMETwoGunConfig.ctrlrName,
        ])

        let plainArgs = launcher.buildArguments(game: game, lightGuns: false)
        XCTAssertFalse(plainArgs.contains("-lightgun"))
        XCTAssertFalse(plainArgs.contains("-ctrlr"))
    }

    @MainActor
    func testUserCtrlrArgumentWinsOverTwoGunCtrlr() {
        let launcher = MAMELauncher(
            executable: "/tmp/mame",
            extraArgs: [],
            lightgunExtraArgs: ["-lightgun", "-ctrlr", "my-custom"],
            romPath: []
        )
        let game = GameDefinition.orphan(emulatorID: "mame", mediaURL: URL(fileURLWithPath: "/tmp/opwolf.zip"))

        let args = launcher.buildArguments(game: game, lightGuns: true)
        XCTAssertEqual(args, ["opwolf", "-lightgun", "-ctrlr", "my-custom"])
        XCTAssertFalse(args.contains(MAMETwoGunConfig.ctrlrName))
    }
}
