import AppKit
import GunCalibrationLib
import HIDAccess
@testable import OmniEmu

/// Pretends to start emulators; none is ever running.
@MainActor
final class IdleProcess: ProcessLaunching {
    var isRunning: Bool { false }
    var launchedPID: Int32? { nil }

    func launch(
        executable: URL, arguments: [String], workingDirectory: URL?, environment: [String: String]?, label: String,
        onTermination: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool { true }

    func terminate() {}
}

struct NoWiiRemotes: WiiRemoteFinder {
    func attached() -> [AttachedWiiRemote] { [] }
}

struct NoPads: SystemPads, PadFinder, HIDPadListing {
    var connected: [SystemPad] { [] }
    nonisolated init() {}
    nonisolated func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { [] }
    nonisolated func attached() -> [ConnectedPad] { [] }
}

struct NoInputs: HIDDeviceListing {
    func devices(matching matches: [HIDDeviceMatch]) -> [HIDDeviceInfo] { [] }
}

struct NoSerialPorts: PortScanning {
    func scan() -> [SerialPortInfo] { [] }
}

/// Finds nothing inside any game file.
struct UnreadableGameFiles: DiscFileReading, NintendoDiscReading, ZipDirectoryReading, XboxDiscReading, XboxPackageReading,
    DiscMetadataReading {
    func generation(ofDisc url: URL) -> XboxGeneration? { nil }
    func package(at url: URL) -> XboxPackage? { nil }
    func contents(ofFile path: String, inImage url: URL, maxBytes: Int) -> Data? { nil }
    func disc(at url: URL) -> NintendoDisc? { nil }
    func members(ofArchive url: URL) -> [ZipMember]? { nil }
    func serial(in url: URL) -> String? { nil }
    func pbpTitle(in url: URL) -> String? { nil }
}

extension PadListerEnvironment {
    static let empty = PadListerEnvironment(inherited: [:], wiiRemotes: NoWiiRemotes())
}

struct SilentCalibration: GunCalibrationCommandPosting, GunCalibrationClosedObserving {
    func post(_ command: GunCalibrationCommand) {}
    func start(handler: @escaping @Sendable (Bool) -> Void) {}
}

@MainActor
final class FakeApp: AppActivating {
    var isActive = false
    private(set) var activations = 0

    func activate() { activations += 1 }
    func yieldActivation(to application: NSRunningApplication) {}
}

@MainActor
final class FakeQuitter: AppQuitting {
    private(set) var quits = 0
    func quit() { quits += 1 }
}

@MainActor
final class FakeMenuBar: MenuBarHosting {
    var mainMenu: NSMenu?
    var windowsMenu: NSMenu?
}

@MainActor
final class FakeAboutPanel: AboutPanelPresenting {
    private(set) var shown: [AboutCredits] = []

    func show(_ credits: AboutCredits) { shown.append(credits) }
}

@MainActor
final class FakeAccessibility: AccessibilityReading {
    var reducesMotion = false
    var isVoiceOverRunning = false
}

@MainActor
final class RecordingLinks: LinkOpening {
    private(set) var opened: [URL] = []

    func open(_ link: URL) { opened.append(link) }
}

@MainActor
final class NoGuns: GunPressMonitor {
    let connectedSlots: Set<Int> = []
    var onConnectionChange: (() -> Void)?
    var onChange: (([Int: Set<PadControl>]) -> Void)?
    func start() {}
    func stop() {}
}

@MainActor
final class NoMouse: MouseCapture {
    var onEnd: ((MouseInput?) -> Void)?
    func start(in window: NSWindow?) {}
    func listen(in window: NSWindow?) {}
    func stop() {}
}

@MainActor
final class NoJoysticks: JoystickConnectionObserver {
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

@MainActor
final class NoFrontmostApp: FrontmostAppObserver {
    var frontmostPID: Int32? { nil }
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
}

/// Names keys by their numbers, whatever keyboard is set up.
struct KeyCodes: KeyNaming {
    func name(of key: KeyInput) -> String { "\(key.code)" }
}

extension Bundle {
    /// OmniEmu.app, which hosts the tests, with its models and tables.
    static let omniEmu = Bundle(for: SelectorPropModels.self)
}

@MainActor
extension ControlsPaneServices {
    static func fake(
        monitor: PadPressMonitor, guns: GunPressMonitor = NoGuns(), mouse: MouseCapture = NoMouse(), defaults: UserDefaults
    ) -> ControlsPaneServices {
        ControlsPaneServices(
            makePadMonitor: { monitor }, makeGunMonitor: { guns }, makeMouseCapture: { mouse },
            makeJoystickObserver: { NoJoysticks() }, mice: NoMice(), captureDevices: NoCaptureDevices(), bluetoothNames: NoBluetoothNames(), keyNames: KeyCodes(), accessibility: FakeAccessibility(), links: RecordingLinks(),
            notifications: NotificationCenter(), defaults: defaults, resources: .omniEmu
        )
    }
}
