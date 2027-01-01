import HIDAccess
import Clocks
import FileAccess
import Foundation
import GameContents
import GameController
import GunIdentity
import PlayerControl

/// What reads the insides of game files.
struct GameFileReaders: Sendable {
    let discs: DiscFileReading
    let nintendoDiscs: NintendoDiscReading
    let zips: ZipDirectoryReading
    let xboxDiscs: XboxDiscReading
    let xboxPackages: XboxPackageReading
    let dosAttributes: DOSFileAttributesReading
    let dosEvidence: DOSGameEvidenceReading

    static func live(files: FileSystem & FileDescribing & FilePartReading) -> GameFileReaders {
        let xbox = XboxGameReaderImpl(files: files)
        let zips = ZipDirectoryReaderImpl(), attributes = DOSFileAttributesReaderImpl(files: files)
        return GameFileReaders(
            discs: ISO9660FileReaderImpl(),
            nintendoDiscs: NintendoDiscReaderImpl(),
            zips: zips,
            xboxDiscs: xbox,
            xboxPackages: xbox,
            dosAttributes: attributes,
            dosEvidence: DOSGameEvidenceReaderImpl(zipReader: zips, attributes: attributes, fs: files)
        )
    }
}

/// What finds the controllers and guns plugged into the Mac.
@MainActor
struct ConnectedDevices {
    let systemPads: SystemPads
    /// The same pads by their HID identity.
    let hidPads: PadFinder & HIDPadListing
    /// Everything there is, also what is no gamepad to macOS.
    let inputs: HIDDeviceListing
    /// What the user called them.
    let bluetoothNames: BluetoothNameReading
    let keyboards: KeyboardListing
    let mice: MouseListing
    let captureDevices: CaptureDeviceListing
    let wiiRemotes: WiiRemoteFinder
    let serialPorts: PortScanning
    /// A port, not open yet.
    let makeSerialPort: () -> SerialPortWriting

    static func live(processes: ProcessRunner) -> ConnectedDevices {
        let inputs = HIDDeviceListerImpl(accepting: { _ in true })
        let keyboardsAndMice = InputListerImpl(devices: inputs, ignoring: PhysicalGunIdentity.isGun)
        return ConnectedDevices(
            systemPads: SystemPadsImpl(),
            hidPads: SystemPadFinderImpl(devices: HIDDeviceListerImpl(accepting: { GCController.supportsHIDDevice($0) })),
            inputs: inputs,
            bluetoothNames: BluetoothNamesImpl(runner: processes),
            keyboards: keyboardsAndMice,
            mice: keyboardsAndMice,
            captureDevices: CaptureDeviceListerImpl(finder: CaptureDeviceFinderImpl(), authorizer: CaptureAuthorizerImpl()),
            wiiRemotes: WiiRemoteFinderImpl(devices: inputs),
            serialPorts: SerialPortScannerImpl(services: SerialServiceListerImpl()),
            makeSerialPort: { POSIXSerialPort() }
        )
    }
}

/// What OmniEmu uses of the Mac it runs on, made once in main.swift. Only
/// the composition roots (`AppAssemblerImpl`, the service factories and the
/// backends' `makeProvider`) hold all of it; everything they build gets the
/// parts it needs and no more.
@MainActor
struct HostServices {
    let files: HostFileSystem
    /// The running OmniEmu, with its helpers and resources.
    let bundle: Bundle
    /// OmniEmu's own.
    let processID: Int32
    /// Such as "14.6.1".
    let macOSVersion: String
    /// OmniEmu's own, which the emulators inherit.
    let environment: [String: String]
    /// Where the user is, as set in System Settings.
    let region: Locale.Region?
    /// How the user writes numbers and money.
    let locale: Locale
    /// How fast the Mac is.
    let chip: MacChip
    let clock: WaitingClock
    let processes: ProcessRunner
    /// Each launcher runs one game at a time, so each gets its own.
    let makeProcessLauncher: @MainActor () -> ProcessLaunching
    /// The same for the built-in player, whose games `playerWindows` shows.
    let makePlayerLauncher: @MainActor () -> ProcessLaunching
    let playerWindows: PlayerWindowHosting
    let network: HTTPClient & HTTPRequestSending & FileDownloading
    let zips: ZipExtracting
    let gameFiles: GameFileReaders
    let devices: ConnectedDevices
    let desktop: DesktopServices

    static func live() -> HostServices {
        let files = FileSystemImpl(), clock = DateClockImpl()
        let processes = ProcessRunnerImpl(fs: files)
        let desktop = DesktopServices.live()
        let devices = ConnectedDevices.live(processes: processes)
        let padNames = PadOwnNamesImpl(pads: devices.hidPads, bluetooth: devices.bluetoothNames)
        let playerWindows = desktop.makePlayerWindows(files: files, clock: clock)
        return HostServices(
            files: files,
            bundle: .main,
            processID: ProcessInfo.processInfo.processIdentifier,
            macOSVersion: {
                "\($0.majorVersion).\($0.minorVersion).\($0.patchVersion)"
            }(ProcessInfo.processInfo.operatingSystemVersion),
            environment: ProcessInfo.processInfo.environment,
            region: Locale.current.region,
            locale: .current,
            chip: .live(),
            clock: clock,
            processes: processes,
            makeProcessLauncher: { ProcessLauncherImpl() },
            makePlayerLauncher: {
                HostedPlayerLauncherImpl(
                    windows: playerWindows,
                    connect: { PadNamingConnectionImpl(PlayerConnectionImpl(to: $0), naming: padNames) },
                    makeProcess: { ProcessLauncherImpl(prepare: $0) }
                )
            },
            playerWindows: playerWindows,
            network: URLSessionHTTPClientImpl(files: files),
            zips: UnzipExtractorImpl(runner: processes),
            gameFiles: .live(files: files),
            devices: devices,
            desktop: desktop
        )
    }

    /// OmniEmu's own per-user folders.
    var standardPaths: AppPaths { .standard(in: files) }

    /// Whose console names to use.
    var consoleNaming: ConsoleNaming { ConsoleNaming(macRegion: ConsoleNameRegion(macRegion: region)) }

    /// What a coin costs at an arcade cabinet.
    var coinPricing: CoinPricing { CoinPricing(locale: locale) }

    /// The language OmniEmu is shown in, which its player follows.
    var language: String? { bundle.preferredLocalizations.first }

    var appVersion: String { bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// The public half of the key that signs OmniEmu's updates and its list
    /// of cores. Without one, no list is trusted.
    var updateKey: Data {
        (bundle.infoDictionary?["SUPublicEDKey"] as? String).flatMap { Data(base64Encoded: $0) } ?? Data()
    }

    /// Lists the games in the user's folders.
    var mediaScanner: MediaScanning { MediaScannerImpl(fs: files) }

    /// The databases and accounts behind the metadata sources.
    func metadataSources(cacheDirectory: URL) -> MetadataSourceServices {
        .standard(
            cacheDirectory: cacheDirectory,
            service: .fromBundle(bundle),
            credentials: KeychainCredentialStoreImpl(),
            network: network,
            extractor: zips,
            fs: files,
            clock: clock
        )
    }

    func menuShortcuts(for config: AppConfig) -> EmulatorMenuShortcutReading {
        EmulatorMenuShortcutReaderImpl(
            executables: config.availableExecutables(fs: files),
            support: files.applicationSupportDirectory,
            fileSystem: files
        )
    }

    /// Feedback for the guns while MAME runs, with the user's own drivers
    /// and per-game rules from OmniEmu's support folder.
    func recoilService(
        config: RecoilConfig, paths: AppPaths, playerForPID: @escaping (Int32) -> Int?
    ) -> RecoilService {
        RecoilService(
            config: config,
            client: MAMEOutputSessionImpl(),
            registry: RecoilService.makeDefaultRegistry(
                plugins: RecoilService.loadPlugins(paths: paths, files: files),
                scanner: devices.serialPorts,
                makeSerial: devices.makeSerialPort
            ),
            loadINI: RecoilService.defaultINILoader(paths: paths, files: files, log: { NSLog("%@", $0) }),
            playerForPID: playerForPID
        )
    }

    var padListerEnvironment: PadListerEnvironment {
        PadListerEnvironment(inherited: environment, wiiRemotes: devices.wiiRemotes)
    }

    /// Sets up the emulators OmniEmu can have a copy of its own of.
    func emulatorInstallers() -> EmulatorInstallerCatalog {
        EmulatorInstallerCatalog(all: [
            EmulatorInstallerImpl(
                backendID: BackendID.mame,
                setup: MAMESetup(
                    mame: .current, files: files, downloader: network,
                    archives: DittoArchiveExtractorImpl(files: files, runner: processes),
                    diskImages: DiskImageReaderImpl(runner: processes, files: files),
                    libraryPaths: LibraryPathRewriterImpl(files: files, runner: processes),
                    runner: processes
                ),
                folder: files.applicationSupportDirectory.appendingPathComponent(OwnMAMEFolder.path, isDirectory: true),
                executableName: OwnMAMEFolder.executableName,
                files: files
            ),
        ])
    }

    /// The folder with the helper tools that ship beside OmniEmu.
    var helpers: URL? { bundle.executableURL?.deletingLastPathComponent() }
}
