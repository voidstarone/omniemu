import Foundation

/// What an installer puts on this Mac, worded for the user.
struct EmulatorRelease: Equatable, Sendable {
    /// With its version, e.g. "MAME 0.289".
    let name: String
    /// Everything to download, in bytes.
    let downloadSize: Int64
    /// What this build cannot do; nil when nothing is missing.
    var limitation: String?
}

enum EmulatorInstallState: Equatable, Sendable {
    case missing
    /// With the step in progress, worded for the user.
    case installing(String)
    case failed(String)
    case installed
}

/// Sets up OmniEmu's own copy of one emulator, on request.
@MainActor
protocol EmulatorInstaller: AnyObject {
    /// The `EmulatorBackend` it is a copy of.
    var backendID: String { get }
    var release: EmulatorRelease { get }
    /// Where the copy is, or will be.
    var executable: String { get }
    var state: EmulatorInstallState { get }
    /// Runs once the copy is ready to be used, also when `install` finds it
    /// there already.
    var onInstalled: (@MainActor () -> Void)? { get set }
    /// Sets the copy up unless that is under way.
    func install()
    /// Runs `handler` whenever `state` changes.
    func addObserver(_ handler: @escaping @MainActor () -> Void)
}

/// The emulators OmniEmu can set up itself.
@MainActor
struct EmulatorInstallerCatalog {
    let all: [EmulatorInstaller]

    func installer(for backendID: String) -> EmulatorInstaller? {
        all.first { $0.backendID == backendID }
    }
}

/// The work of setting an emulator up, off the main thread.
protocol EmulatorSetup: Sendable {
    var release: EmulatorRelease { get }
    /// Leaves a complete copy at `folder`, or nothing when it throws.
    /// `report` is told each step as it starts.
    func run(into folder: URL, report: @escaping @Sendable (String) -> Void) async throws
}

struct EmulatorInstallError: LocalizedError, Equatable {
    let reason: String
    init(_ reason: String) { self.reason = reason }
    var errorDescription: String? { reason }
}

@MainActor
final class EmulatorInstallerImpl: EmulatorInstaller {
    let backendID: String
    var onInstalled: (@MainActor () -> Void)?

    private let setup: EmulatorSetup
    private let folder: URL
    private let executableName: String
    private let files: FileReading
    /// The step in progress; nil while nothing is being set up.
    private var step: String?
    private var failure: String?
    private var observers: [@MainActor () -> Void] = []

    init(backendID: String, setup: EmulatorSetup, folder: URL, executableName: String, files: FileReading) {
        self.backendID = backendID
        self.setup = setup
        self.folder = folder
        self.executableName = executableName
        self.files = files
    }

    var release: EmulatorRelease { setup.release }

    var executable: String { folder.appendingPathComponent(executableName).path }

    var state: EmulatorInstallState {
        if let step { return .installing(step) }
        if files.isExecutableFile(atPath: executable) { return .installed }
        return failure.map(EmulatorInstallState.failed) ?? .missing
    }

    func addObserver(_ handler: @escaping @MainActor () -> Void) { observers.append(handler) }

    func install() {
        switch state {
        case .installing:
            return
        case .installed:
            onInstalled?()
        case .missing, .failed:
            failure = nil
            show(step: String(localized: "Starting…"))
            Task { await runSetup() }
        }
    }

    private func runSetup() async {
        do {
            try await setup.run(into: folder) { [weak self] step in
                Task { @MainActor [weak self] in self?.report(step) }
            }
            NSLog("OmniEmu: set up %@ in %@", release.name, folder.path)
            show(step: nil)
            onInstalled?()
        } catch {
            NSLog("OmniEmu: cannot set up %@: %@", release.name, error.localizedDescription)
            failure = error.localizedDescription
            show(step: nil)
        }
    }

    /// A report can arrive after the work it is about has ended.
    private func report(_ step: String) {
        guard self.step != nil else { return }
        show(step: step)
    }

    private func show(step: String?) {
        self.step = step
        observers.forEach { $0() }
    }
}
