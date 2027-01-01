import XCTest
@testable import OmniEmu

/// A core store whose downloads run until the test ends them.
@MainActor
final class FakeSetupCores: LibretroCoreStore {
    var installed: Set<String> = []
    var failures: [String: String] = [:]
    private(set) var installing: Set<String> = []
    private var observers: [@MainActor () -> Void] = []

    func installedCore(_ core: LibretroCoreID) -> URL? {
        installed.contains(core.name) ? URL(fileURLWithPath: "/cores/\(core.fileName)") : nil
    }
    func install(_ core: LibretroCoreID) {
        guard !installed.contains(core.name) else { return }
        installing.insert(core.name)
        observers.forEach { $0() }
    }
    func updateInstalled(_ cores: [LibretroCoreID]) async {}
    func isOutdated(_ core: LibretroCoreID) -> Bool { false }
    func finish(_ core: LibretroCoreID) {
        installing.remove(core.name)
        observers.forEach { $0() }
    }
    func failure(of core: LibretroCoreID) -> String? { failures[core.name] }
    func isInstalling(_ core: LibretroCoreID) -> Bool { installing.contains(core.name) }
    func addObserver(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }
}

@MainActor
private final class FakeInstaller: EmulatorInstaller {
    let backendID = BackendID.mame
    let release = EmulatorRelease(name: "MAME 1", downloadSize: 1_000_000)
    let executable = "/own/mame"
    var state = EmulatorInstallState.missing
    var onInstalled: (@MainActor () -> Void)?
    private(set) var installCount = 0

    func install() {
        installCount += 1
        state = .installing("Downloading…")
    }
    func addObserver(_ handler: @escaping @MainActor () -> Void) {}
}

@MainActor
final class SetupChoicesTests: XCTestCase {
    private let cores = FakeSetupCores()
    private let installer = FakeInstaller()

    private func makeChoices(_ emulatorIDs: [String]) -> SetupChoices {
        SetupChoices(
            detect: { emulatorIDs.map { EmulatorConfig(id: $0, displayName: $0, executable: "/bin/\($0)") } },
            installers: EmulatorInstallerCatalog(all: [installer]),
            cores: cores
        )
    }

    private var base: AppConfig {
        let folder = URL(fileURLWithPath: "/tmp/support")
        var config = AppConfig(
            emulators: [], disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false, thumbnailSystems: [:],
            recoil: RecoilConfig(), sindenBorder: SindenBorderConfig(),
            paths: AppPaths(supportDirectory: folder, cacheDirectory: folder), configDirectory: folder
        )
        config.setupCompleted = false
        return config
    }

    private func row(_ id: SetupChoiceRow.ID, in choices: SetupChoices) throws -> SetupChoiceRow {
        try XCTUnwrap(choices.groups.flatMap(\.rows).first { $0.id == id })
    }

    // MARK: - The list

    func testOffersEachCoreOnceWithAllItsConsoles() throws {
        let offers = SetupCoreOffer.offers()
        XCTAssertEqual(Set(offers.map(\.core)).count, offers.count)
        XCTAssertEqual(
            offers.reduce(0) { $0 + $1.consoles.count }, LibretroSystem.all.filter { $0.core.source != nil }.count
        )
        XCTAssertEqual(offers.contains { $0.core == .cemu }, LibretroCoreSource.omniEmu != nil, "only where it runs")
        let gambatte = try XCTUnwrap(offers.first { $0.core == .gambatte })
        XCTAssertFalse(gambatte.isOnDemand)
        XCTAssertEqual(gambatte.consoles.map(\.key), ["gb", "gbc"])
    }

    func testEveryCoreStartsTickedAndLargeOnesWaitForGames() throws {
        let choices = makeChoices([BackendID.libretro])
        XCTAssertTrue(try row(.core("nestopia"), in: choices).isSelected)
        XCTAssertTrue(try row(.core("rpcs3"), in: choices).isSelected)
        XCTAssertEqual(try row(.core("rpcs3"), in: choices).status, "When needed")
        XCTAssertEqual(try row(.core("nestopia"), in: choices).status, "Download")
        choices.startDownloads()
        XCTAssertEqual(cores.installing, ["nestopia", "gambatte", "ares"])
    }

    func testMAMEIsNotDownloadedWhereTheBuiltInPlayerRunsArcade() throws {
        let choices = makeChoices([BackendID.libretro])
        XCTAssertFalse(try row(.emulator(BackendID.mame), in: choices).isSelected)
        XCTAssertTrue(try row(.emulator(BackendID.mame), in: makeChoices([])).isSelected)
        XCTAssertTrue(try row(.emulator(BackendID.mame), in: makeChoices([BackendID.libretro, BackendID.mame])).isSelected, "it is here")
    }

    func testMissingEmulatorsComeLastAndCannotBeTicked() throws {
        let choices = makeChoices([BackendID.pcsx2])
        let emulators = try XCTUnwrap(choices.groups.first).rows
        XCTAssertEqual(emulators.map(\.id), [.emulator(BackendID.mame), .emulator(BackendID.pcsx2)])
        XCTAssertEqual(emulators[0].status, "Download")
        XCTAssertTrue(emulators[0].canLocate, "a MAME anywhere on the Mac can be used instead")
        XCTAssertEqual(emulators[1].status, "Installed")
        XCTAssertTrue(try XCTUnwrap(choices.groups.last).rows.allSatisfy { !$0.canToggle && !$0.isSelected })
    }

    func testWithoutThePlayerNoCoresAreOffered() {
        let choices = makeChoices([])
        XCTAssertFalse(choices.groups.flatMap(\.rows).contains { if case .core = $0.id { true } else { false } })
        choices.startDownloads()
        XCTAssertEqual(cores.installing, [])
    }

    // MARK: - Downloads

    func testDownloadsWhatIsTickedAndLocksIt() throws {
        let choices = makeChoices([BackendID.libretro])
        choices.select(.core("nestopia"), false)
        choices.select(.core("mgba"), true)
        choices.select(.emulator(BackendID.mame), true)
        choices.startDownloads()

        XCTAssertEqual(cores.installing, ["gambatte", "mgba", "ares"])
        XCTAssertEqual(installer.installCount, 1)
        XCTAssertFalse(try row(.core("mgba"), in: choices).canToggle)
        XCTAssertFalse(try row(.emulator(BackendID.mame), in: choices).canToggle)
        XCTAssertTrue(choices.downloading.contains("MAME 1"))
    }

    func testMAMEIsNotDownloadedWhenUntickedOrLocated() {
        let unticked = makeChoices([])
        unticked.select(.emulator(BackendID.mame), false)
        unticked.startDownloads()
        let located = makeChoices([])
        located.locate(BackendID.mame, executable: "/elsewhere/mame")
        located.startDownloads()

        XCTAssertEqual(installer.installCount, 0)
        XCTAssertEqual(
            located.apply(to: base, lightGunsEnabled: false).emulators.map(\.executable), ["/elsewhere/mame"]
        )
    }

    func testFailuresAreNamed() {
        cores.failures = ["nestopia": "offline"]
        installer.state = .failed("offline")
        XCTAssertEqual(makeChoices([BackendID.libretro]).failed, ["MAME 1", "Nestopia"])
        XCTAssertEqual(makeChoices([BackendID.mame]).failed, ["Nestopia"], "a MAME that is here did not fail")
    }

    // MARK: - Result

    func testUntickedEmulatorsAreDisabled() {
        let choices = makeChoices([BackendID.pcsx2, BackendID.dolphin])
        choices.select(.emulator(BackendID.dolphin), false)
        let config = choices.apply(to: base, lightGunsEnabled: true)

        XCTAssertEqual(config.emulators.map(\.id), [BackendID.pcsx2])
        XCTAssertEqual(config.disabledEmulatorIDs, [BackendID.dolphin])
        XCTAssertTrue(config.gunDaemonEnabled)
        XCTAssertTrue(config.setupCompleted)
    }

    func testTickedCoresRunTheirConsolesWithoutPicks() {
        let config = makeChoices([BackendID.duckStation, BackendID.libretro]).apply(to: base, lightGunsEnabled: false)
        XCTAssertEqual(config.consoleEmulators, [:])
        XCTAssertEqual(config.emulatorSelection.emulatorID(for: "psx"), BackendID.libretro)
        XCTAssertEqual(config.emulatorSelection.emulatorID(for: "sms"), BackendID.libretro)
    }

    func testAnUntickedCoreLeavesItsConsolesToAnotherEmulator() {
        let choices = makeChoices([BackendID.duckStation, BackendID.libretro])
        choices.select(.core("mednafen_psx_hw"), false)
        choices.select(.core("mgba"), false)
        let config = choices.apply(to: base, lightGunsEnabled: false)
        XCTAssertEqual(config.emulatorSelection.emulatorID(for: "psx"), BackendID.duckStation)
        XCTAssertNil(config.consoleEmulators["gba"], "nothing else runs it")
    }

    func testOnlyACoreTheUserTickedReplacesAPick() {
        var picked = base
        picked.consoleEmulators = ["psx": BackendID.duckStation, "ps2": BackendID.pcsx2]
        let choices = makeChoices([BackendID.duckStation, BackendID.pcsx2, BackendID.libretro])
        choices.select(.core("mednafen_psx_hw"), true)
        let config = choices.apply(to: picked, lightGunsEnabled: false)
        XCTAssertEqual(config.consoleEmulators, ["psx": BackendID.libretro, "ps2": BackendID.pcsx2])
        XCTAssertTrue(config.platforms.contains { $0.key == "psx" })
    }

    func testWithoutAnyCoreThePlayerIsOff() {
        let choices = makeChoices([BackendID.libretro])
        SetupCoreOffer.offers().forEach { choices.select(.core($0.core.name), false) }
        let config = choices.apply(to: base, lightGunsEnabled: false)
        XCTAssertTrue(config.emulators.isEmpty)
        XCTAssertEqual(config.disabledEmulatorIDs, [BackendID.libretro])
    }
}
