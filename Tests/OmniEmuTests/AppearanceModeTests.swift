import AppKit
import GunCalibrationLib
import XCTest
@testable import OmniEmu

/// Light, Dark and Auto: how the choice is stored and reaches the windows.
@MainActor
final class AppearanceModeTests: XCTestCase {
    private func decoded(_ values: [String: Any]) throws -> AppConfig {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        return try PropertyListDecoder.forConfig().decode(AppConfig.self, from: data)
    }

    private func gray(_ color: CGColor?) throws -> CGFloat {
        let color = try XCTUnwrap(color.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
        return color.brightnessComponent
    }

    // MARK: - Config

    func testConfigsWithoutAUsableChoiceStayDark() throws {
        XCTAssertEqual(try decoded([:]).appearanceMode, .dark)
        XCTAssertEqual(try decoded(["appearanceMode": "sepia"]).appearanceMode, .dark)
        XCTAssertEqual(try decoded(["appearanceMode": "automatic"]).appearanceMode, .automatic)
    }

    // MARK: - Applying

    func testAnOpenWindowSwitchesAtOnce() {
        let app = NSApplication.shared
        let before = app.appearance
        defer { app.appearance = before }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let switcher = AppearanceSwitcherImpl(target: app)

        switcher.use(.light)
        XCTAssertFalse(window.effectiveAppearance.isDark)
        switcher.use(.dark)
        XCTAssertTrue(window.effectiveAppearance.isDark)
        switcher.use(.automatic)
        XCTAssertNil(app.appearance, "macOS decides")
    }

    func testAutoFollowsWhatItIsInAndTheOthersDoNot() {
        // The outer view stands in for macOS.
        let system = NSView(), app = NSView()
        system.addSubview(app)
        let switcher = AppearanceSwitcherImpl(target: app)

        switcher.use(.automatic)
        for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            system.appearance = NSAppearance(named: name)
            XCTAssertEqual(app.effectiveAppearance.isDark, name == .darkAqua)
        }
        switcher.use(.dark)
        XCTAssertTrue(app.effectiveAppearance.isDark)
        system.appearance = NSAppearance(named: .darkAqua)
        switcher.use(.light)
        XCTAssertFalse(app.effectiveAppearance.isDark)
        switcher.use(.automatic)
        XCTAssertTrue(app.effectiveAppearance.isDark)
    }

    func testAChangedConfigReachesTheAppAtOnce() {
        let assembler = AppearanceOnlyAssembler()
        let delegate = AppDelegate(assembler: assembler)
        var config = AppConfig(
            emulators: [], disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false, thumbnailSystems: [:],
            paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        for mode in [AppearanceMode.light, .automatic] {
            config.appearanceMode = mode
            delegate.apply(config)
        }
        XCTAssertEqual(assembler.recorder.modes, [.light, .automatic])
    }

    // MARK: - Colours of layers

    func testLayersFollowTheAppearance() throws {
        let view = FilledView(fill: LibraryColors.background)
        view.appearance = NSAppearance(named: .aqua)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.displayIfNeeded()
        XCTAssertGreaterThan(try gray(view.layer?.backgroundColor), 0.9)

        view.appearance = NSAppearance(named: .darkAqua)
        view.displayIfNeeded()
        XCTAssertLessThan(try gray(view.layer?.backgroundColor), 0.2)
    }

    func testTheBarBelowAGameFollowsTheAppearanceAndTheTimerOnItStaysDark() throws {
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let bar = StatusBar(player: nil), overlay = TimerOverlay()
        for view in [bar, overlay] as [NSView] {
            view.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
            window.contentView?.addSubview(view)
        }
        for name in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            window.appearance = NSAppearance(named: name)
            [bar, overlay].forEach { $0.displayIfNeeded() }
            let shade = try gray(bar.layer?.backgroundColor)
            XCTAssertEqual(bar.effectiveAppearance.isDark, name == .darkAqua)
            XCTAssertEqual(shade < 0.5, name == .darkAqua)
            XCTAssertTrue(overlay.effectiveAppearance.isDark)
            XCTAssertLessThan(try gray(overlay.layer?.backgroundColor), 0.1)
            XCTAssertEqual(overlay.layer?.cornerRadius, 8)
        }
    }
}

/// Has nothing but the appearance: no guns, no services, no windows.
@MainActor
private final class AppearanceOnlyAssembler: AppAssembling {
    private final class NoAimCorrection: GunAimCorrectionSyncing {
        func sync(_ calibration: [Int: GunCalibrationConfig]?) {}
    }

    let recorder = RecordingAppearance()
    var appearance: AppearanceSwitching { recorder }
    let app: AppActivating = FakeApp()
    let aboutPanel: AboutPanelPresenting = FakeAboutPanel()
    let updates: (UpdateChecking & UpdatePreferences)? = nil
    var coreUpdates: CoreUpdateChecking { unneeded() }
    var cabinetMemory: CabinetModeMemory { unneeded() }
    let features: FeatureReading & FeatureFollowing & FeatureSwitching = FeatureTogglesImpl()
    var tvSwitch: TVSwitch { unneeded() }
    var macView: MacViewChoosing { unneeded() }
    var gameFoldersNotice: NoGameFoldersNotice { unneeded() }
    let aimCorrectionSync: GunAimCorrectionSyncing = NoAimCorrection()
    var calibrationHelper: GunCalibrationCommandPosting { unneeded() }
    let controlChoices = ControlChoiceCatalog.standard
    let emulatorInstallers = EmulatorInstallerCatalog(all: [])

    private func unneeded(_ name: String = #function) -> Never { fatalError("\(name) is not part of this test") }

    var menuHost: MenuBarHosting { unneeded() }
    var links: LinkOpening { unneeded() }
    var oldData: OldDataTakingOver { unneeded() }
    func loadConfig() -> AppConfig { unneeded() }
    func save(_ config: AppConfig) throws {}
    func aboutCredits(for config: AppConfig) -> AboutCredits { unneeded() }
    func config(for installer: EmulatorInstaller) -> EmulatorConfig? { nil }
    func executables(of config: AppConfig) -> [String: URL] { [:] }
    func syncGunCursor(with config: AppConfig) {}
    func makeLocalGames() -> LocalGameStoring & LocalGameDisposing { unneeded() }
    func makeSinden(status: SindenStatusDisplay) -> SindenModeCoordinator { unneeded() }
    func makeRecoil(status: RecoilStatusDisplay, onSessionChanged: @escaping @MainActor (Bool) -> Void) -> RecoilCoordinator { unneeded() }
    func makeSetupAssistant(
        config: AppConfig, onComplete: @escaping @MainActor (AppConfig) -> Void
    ) -> SetupAssistantWindowController { unneeded() }
    func makeLaunchServices(
        config: AppConfig, sinden: SindenModeCoordinator, localGames: LocalGameStoring, hooks: LaunchServicesFactory.Hooks
    ) -> LaunchServices { unneeded() }
    func makePreferences(
        config: AppConfig, accounts: MetadataAccounts?, onApply: @escaping @MainActor (AppConfig) -> Void,
        onSyncMedia: @escaping @MainActor () -> Void
    ) -> PreferencesWindowController { unneeded() }
    func connect(_ preferences: PreferencesWindowController, to services: LaunchServices) {}
}
