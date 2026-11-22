import XCTest
@testable import mamer

final class SetupWizardTests: XCTestCase {
    private func emulator(_ id: String) -> EmulatorConfig {
        EmulatorConfig(id: id, displayName: id.uppercased(), executable: "/usr/bin/false")
    }

    private func baseConfig(emulators: [EmulatorConfig] = []) -> AppConfig {
        AppConfig(
            emulators: emulators,
            disabledEmulatorIDs: [],
            cabinetScreenIndex: 0,
            downloadArtwork: false,
            thumbnailSystems: [:],
            recoil: RecoilConfig(),
            sindenBorder: SindenBorderConfig(),
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            )
        )
    }

    // MARK: - SetupSelection.apply

    func testApplyKeepsSelectedEmulatorsAndMarksSetupComplete() {
        let mame = emulator("mame")
        let pcsx2 = emulator("pcsx2")
        let updated = SetupSelection.apply(base: baseConfig(), selected: [mame, pcsx2], disabledIDs: ["duckstation"])

        XCTAssertEqual(updated.emulators.map(\.id), ["mame", "pcsx2"])
        XCTAssertEqual(updated.disabledEmulatorIDs, ["duckstation"])
        XCTAssertTrue(updated.setupCompleted)
    }

    func testApplyPreservesOtherConfigFields() {
        var base = baseConfig()
        base.downloadArtwork = true
        base.cabinetScreenIndex = 1
        base.recoil?.port = 9999

        let updated = SetupSelection.apply(base: base, selected: [emulator("mame")], disabledIDs: [])

        XCTAssertTrue(updated.downloadArtwork)
        XCTAssertEqual(updated.cabinetScreenIndex, 1)
        XCTAssertEqual(updated.recoil?.port, 9999)
    }

    func testApplyMergesDisabledIDs() {
        let updated = SetupSelection.apply(
            base: baseConfig(),
            selected: [emulator("mame")],
            disabledIDs: []
        )
        let updatedAgain = SetupSelection.apply(
            base: updated,
            selected: [emulator("mame")],
            disabledIDs: ["pcsx2"]
        )
        XCTAssertEqual(updatedAgain.disabledEmulatorIDs, ["pcsx2"])
    }

    // MARK: - Legacy config decoding

    /// Configs written before the wizard existed have no setupCompleted key
    /// and must be treated as already set up.
    func testLegacyConfigWithoutSetupCompletedDecodesAsComplete() throws {
        let json = """
        {
            "emulators": [],
            "disabledEmulatorIDs": [],
            "cabinetScreenIndex": 0,
            "downloadArtwork": false,
            "thumbnailSystems": {}
        }
        """
        let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
        XCTAssertTrue(decoded.setupCompleted)
    }

    func testFreshDefaultsRequireSetup() {
        let config = AppConfig.makeDefault(
            fs: NoEmulatorsFS(),
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            )
        )
        XCTAssertFalse(config.setupCompleted)
    }

    private struct NoEmulatorsFS: FileSystem {
        func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool { false }
        func isExecutableFile(atPath path: String) -> Bool { false }
        func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] { [] }
        func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}
        func removeItem(at url: URL) throws {}
        func readData(from url: URL) throws -> Data { throw CocoaError(.fileReadNoSuchFile) }
        func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {}
    }
}
