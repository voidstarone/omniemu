import Clocks
import Foundation
import PlayerControl
@testable import OmniEmu

/// Where tests pretend OmniEmu keeps its files and runs from.
extension AppPaths {
    static let fixture = AppPaths(
        supportDirectory: URL(fileURLWithPath: "/fake/support", isDirectory: true),
        cacheDirectory: URL(fileURLWithPath: "/fake/cache", isDirectory: true)
    )
}

extension ConfigSurroundings {
    static let fixture = ConfigSurroundings(
        paths: .fixture, application: URL(fileURLWithPath: "/fake/OmniEmu.app", isDirectory: true)
    )
}

extension PropertyListDecoder {
    /// Decodes a config as the app does on launch.
    static func forConfig() -> PropertyListDecoder {
        let decoder = PropertyListDecoder()
        decoder.userInfo = ConfigSurroundings.fixture.userInfo
        return decoder
    }
}

extension JSONDecoder {
    /// Decodes a config as the app does the ones earlier versions wrote.
    static func forConfig() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.userInfo = ConfigSurroundings.fixture.userInfo
        return decoder
    }
}

@MainActor
final class RecordingAppearance: AppearanceSwitching {
    private(set) var modes: [AppearanceMode] = []
    func use(_ mode: AppearanceMode) { modes.append(mode) }
}

/// Answers nothing.
struct OfflineNetwork: HTTPClient, HTTPRequestSending, FileDownloading {
    func get(_ url: URL) async -> HTTPResponse { .failed("offline") }
    func send(_ request: URLRequest) async -> HTTPResponse { .failed("offline") }
    func download(_ url: URL, to destination: URL) async -> HTTPResponse { .failed("offline") }
}

struct UnreadableArchives: ZipExtracting, ArchiveExtracting {
    struct Damaged: Error {}
    func extract(member: String, from archive: URL, into directory: URL) async throws -> URL { throw Damaged() }
    func extract(_ archive: URL, to destination: URL) throws { throw Damaged() }
}

struct NoPackageInstaller: PackageInstalling {
    func install(_ package: URL) throws(PackageInstallError) -> PackageInstallOutcome { throw .timedOut(package.path) }
}

@MainActor
final class NoSindenHelper: SindenBorderShowing {
    func show(pid: Int32?) {}
    func hide() {}
    func updateThickness(_ fraction: Double) {}
    func shutdown() {}
}

@MainActor
struct NoCalibrationHelper: GunCalibrationHelperLaunching {
    func launch(screenIndex: Int, onExit: @escaping @MainActor @Sendable () -> Void) -> GunCalibrationHelperProcess? { nil }
}

struct NoFileRevealer: FileRevealing {
    func reveal(_ url: URL) {}
}

extension MetadataSourceServices {
    /// No accounts, and databases that cannot be downloaded.
    static func fake() -> MetadataSourceServices {
        .standard(
            cacheDirectory: AppPaths.fixture.cacheDirectory, service: nil, credentials: NoCredentials(),
            network: OfflineNetwork(), extractor: UnreadableArchives(), fs: FakeFS(), clock: DateClockImpl()
        )
    }
}

private struct NoCredentials: CredentialStore {
    func credentials(for agentID: String) -> AgentCredentials? { nil }
    func save(_ credentials: AgentCredentials, for agentID: String) throws {}
    func remove(for agentID: String) {}
}

@MainActor
extension HostServices {
    /// A Mac with nothing on its disk, no network and no programs to run.
    static func fake(files: HostFileSystem = FakeFS(), bundle: Bundle = Bundle(for: FakeFS.self)) -> HostServices {
        HostServices(
            files: files,
            bundle: bundle,
            processID: 1,
            macOSVersion: "14.0.0",
            environment: [:],
            region: .unitedStates,
            locale: Locale(identifier: "en_US"),
            chip: MacChip(name: nil),
            clock: StubWaitingClock(),
            processes: ScriptedProcessRunner.failingToLaunch(),
            makeProcessLauncher: { IdleProcess() },
            makePlayerLauncher: { IdleProcess() },
            playerWindows: NoPlayerWindows(),
            network: OfflineNetwork(),
            zips: UnreadableArchives(),
            gameFiles: .unreadable(files: files),
            devices: .none,
            desktop: .fake()
        )
    }
}

extension GameFileReaders {
    static func unreadable(files: FileSystem & FileDescribing) -> GameFileReaders {
        let contents = UnreadableGameFiles(), attributes = DOSFileAttributesReaderImpl(files: files)
        return GameFileReaders(
            discs: contents, nintendoDiscs: contents, zips: contents,
            xboxDiscs: contents, xboxPackages: contents, dosAttributes: attributes,
            dosEvidence: DOSGameEvidenceReaderImpl(zipReader: contents, attributes: attributes, fs: files)
        )
    }
}

struct NoKeyboards: KeyboardListing {
    func keyboards() -> [ConnectedKeyboard] { [] }
}

struct NoBluetoothNames: BluetoothNameReading {
    func names() -> [String: String] { [:] }
}

struct NoCaptureDevices: CaptureDeviceListing {
    func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice] { [] }
    func isRefused(_ kind: CaptureKind) -> Bool { false }
}

struct NoMice: MouseListing {
    func mice() -> [ConnectedMouse] { [] }
}

@MainActor
extension ConnectedDevices {
    static let none = ConnectedDevices(
        systemPads: NoPads(), hidPads: NoPads(), inputs: NoInputs(), bluetoothNames: NoBluetoothNames(), keyboards: NoKeyboards(), mice: NoMice(), captureDevices: NoCaptureDevices(), wiiRemotes: NoWiiRemotes(), serialPorts: NoSerialPorts(),
        makeSerialPort: { FakeSerialPort() }
    )
}

@MainActor
extension DesktopServices {
    static func fake() -> DesktopServices {
        DesktopServices(
            app: FakeApp(), quitter: FakeQuitter(), menuHost: FakeMenuBar(), aboutPanel: FakeAboutPanel(), appearance: RecordingAppearance(), updates: nil, accessibility: FakeAccessibility(), links: RecordingLinks(), frontmostApp: NoFrontmostApp(),
            fileRevealer: { _ in NoFileRevealer() }, visibleWindows: { [] }, menuBarHeight: { 24 },
            screenCovering: RecordingScreenCovering(),
            defaults: UserDefaults(suiteName: "omniemu-tests")!, notifications: NotificationCenter(),
            helperSignals: DistributedNotificationCenter(), clock: StubUptimeClock { 0 }
        )
    }
}

extension DolphinPadConfigWriter {
    static func fixture(fs: FakeFS) -> DolphinPadConfigWriter {
        DolphinPadConfigWriter(
            root: userDirectory(arguments: [], home: fs.homeDirectory), fileSystem: fs, discReader: UnreadableGameFiles()
        )
    }
}

@MainActor
extension RetroArchPadConfig {
    static func fixture(fs: FileSystem) -> RetroArchPadConfig {
        RetroArchPadConfig(
            settingsFile: URL(fileURLWithPath: "/fake/retroarch.cfg"),
            launchDirectory: URL(fileURLWithPath: "/fake/retroarch-launch"),
            fileSystem: fs, systemPads: NoPads()
        )
    }
}
