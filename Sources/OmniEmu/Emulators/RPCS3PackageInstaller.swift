import Clocks
import Foundation

/// What an install put in place: the package's header and the .rap
/// licences copied beside it.
struct PackageInstallOutcome: Equatable, Sendable {
    let package: PS3PackageInfo
    /// File names of the licences copied into the user's exdata folder.
    let copiedLicences: [String]
}

enum PackageInstallError: Error, LocalizedError, Equatable {
    case notAPackage(String)
    case launchFailed(String)
    /// RPCS3 reported the install as failed.
    case installFailed(String)
    /// RPCS3 exited before it reported a result.
    case closedEarly(String)
    case timedOut(String)
    case licenceCopyFailed(String)

    var errorDescription: String? {
        switch self {
        case .notAPackage(let name):
            return String(localized: "\(name) is not a PS3 package.")
        case .launchFailed(let reason):
            return String(localized: "RPCS3 could not be started: \(reason)")
        case .installFailed(let name):
            return String(localized: "RPCS3 could not install \(name). Its log (Help > Show Log in RPCS3) has the details.")
        case .closedEarly(let name):
            return String(localized: "RPCS3 closed before it finished installing \(name).")
        case .timedOut(let name):
            return String(localized: "Installing \(name) took too long and was stopped.")
        case .licenceCopyFailed(let reason):
            return String(localized: "The package was installed, but its licence could not be copied: \(reason)")
        }
    }
}

/// Installs packages into an emulator's virtual hard disk.
protocol PackageInstalling: Sendable {
    /// Installs `package`, blocking until done; call off the main thread.
    func install(_ package: URL) throws(PackageInstallError) -> PackageInstallOutcome
}

// MARK: - Process supervision

/// A child process started for one job and stopped once the job is done.
protocol SupervisedProcess: AnyObject, Sendable {
    var isRunning: Bool { get }
    /// Asks the process to quit and kills it when it does not.
    func stop()
}

protocol SupervisedProcessLaunching: Sendable {
    func launch(executable: String, arguments: [String]) throws -> SupervisedProcess
}

struct SupervisedProcessLauncherImpl: SupervisedProcessLaunching {
    let clock: WaitingClock

    func launch(executable: String, arguments: [String]) throws -> SupervisedProcess {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: executable).deletingLastPathComponent()
        // RPCS3 writes plenty to stdout/stderr; nothing reads it, so a
        // pipe would fill up and stall it.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return SupervisedProcessImpl(process, clock: clock)
    }
}

/// What stopping a process takes.
protocol StoppableProcess: AnyObject {
    var isRunning: Bool { get }
    func terminate()
    func kill()
    func waitUntilExit()
}

extension Process: StoppableProcess {
    func kill() { _ = Darwin.kill(processIdentifier, SIGKILL) }
}

final class SupervisedProcessImpl: SupervisedProcess, @unchecked Sendable {
    private let process: StoppableProcess
    private let clock: WaitingClock
    private let killGracePeriod: TimeInterval = 5

    init(_ process: StoppableProcess, clock: WaitingClock) {
        self.process = process
        self.clock = clock
    }

    var isRunning: Bool { process.isRunning }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = clock.now.addingTimeInterval(killGracePeriod)
        while process.isRunning, clock.now < deadline {
            clock.sleep(for: 0.1)
        }
        if process.isRunning {
            process.kill()
        }
        process.waitUntilExit()
    }
}

// MARK: - RPCS3 log

/// The RPCS3 log of the run that was started for an install. RPCS3 starts
/// a fresh log each launch, so a log last written before the launch
/// belongs to an earlier run and is ignored.
protocol RPCS3LogSource: Sendable {
    /// The log text when it was written at or after `launch`, else nil.
    func text(writtenSince launch: Date) -> String?
}

struct RPCS3LogSourceImpl: RPCS3LogSource {
    let logFile: URL
    let files: FileReading & FileDescribing

    func text(writtenSince launch: Date) -> String? {
        guard
            let file = try? files.describe(logFile),
            file.modified >= launch,
            let data = try? files.readData(from: logFile)
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// How RPCS3 reports a package install in its log. With --installpkg the
/// GUI installs, logs one of these lines and then stays open, so the log
/// is the only signal that the install is over.
enum RPCS3InstallLog {
    enum Result: Equatable {
        case succeeded
        case failed
    }

    static func result(in log: String, package: URL) -> Result? {
        if log.contains("Successfully installed \(package.path)") {
            return .succeeded
        }
        if log.contains("Failed to install") {
            return .failed
        }
        return nil
    }
}

// MARK: - Licences

/// Finds the .rap licences shipped beside a package: a file named after
/// the package's content ID, in the package's folder or in an "exdata"
/// folder next to it (the layout of PS3 dumps).
enum RAPLicenceLocator {
    static func licences(for contentID: String, besidePackage package: URL, fs: FileSystem) -> [URL] {
        let wanted = "\(contentID).rap".lowercased()
        let folder = package.deletingLastPathComponent()
        let options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles]
        let siblings = (try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: options)) ?? []
        let exdataFolders = siblings.filter { $0.lastPathComponent.lowercased() == "exdata" }
        let candidates = siblings + exdataFolders.flatMap {
            (try? fs.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: options)) ?? []
        }
        return candidates
            .filter { $0.lastPathComponent.lowercased() == wanted }
            .sorted { $0.path < $1.path }
    }
}

// MARK: - Installer

/// Installs PS3 packages with RPCS3's own installer (`rpcs3 --installpkg`),
/// then copies the matching .rap licence into the user's exdata folder.
/// RPCS3 refuses to install with --no-gui, so its window shows while it
/// works; it is closed again once the log reports the result.
struct RPCS3PackageInstallerImpl: PackageInstalling {
    let executable: String
    let dataDirectory: RPCS3DataDirectory
    let fs: FileSystem & FileDescribing
    let launcher: SupervisedProcessLaunching
    let log: RPCS3LogSource
    /// Large games copied from a network volume take a while.
    var timeout: TimeInterval = 60 * 60
    var pollInterval: TimeInterval = 1
    let clock: WaitingClock
    let readPackage: @Sendable (URL) -> PS3PackageInfo?

    static func arguments(for package: URL) -> [String] {
        ["--installpkg", package.path]
    }

    func install(_ package: URL) throws(PackageInstallError) -> PackageInstallOutcome {
        let name = package.lastPathComponent
        guard let info = readPackage(package) else { throw PackageInstallError.notAPackage(name) }

        // Whole seconds: file modification dates can be truncated.
        let launchedAt = Date(timeIntervalSince1970: clock.now.timeIntervalSince1970.rounded(.down))
        let process: SupervisedProcess
        do {
            process = try launcher.launch(executable: executable, arguments: Self.arguments(for: package))
        } catch {
            throw PackageInstallError.launchFailed(error.localizedDescription)
        }
        defer { process.stop() }

        let deadline = launchedAt.addingTimeInterval(timeout)
        while true {
            let running = process.isRunning
            if let text = log.text(writtenSince: launchedAt),
               let result = RPCS3InstallLog.result(in: text, package: package) {
                guard result == .succeeded else { throw PackageInstallError.installFailed(name) }
                break
            }
            guard running else { throw PackageInstallError.closedEarly(name) }
            guard clock.now < deadline else { throw PackageInstallError.timedOut(name) }
            clock.sleep(for: pollInterval)
        }

        let copied = try copyLicences(for: info, besidePackage: package)
        return PackageInstallOutcome(package: info, copiedLicences: copied)
    }

    /// Copies licences matching the package into exdata; a licence that is
    /// already there is left alone.
    func copyLicences(for info: PS3PackageInfo, besidePackage package: URL) throws(PackageInstallError) -> [String] {
        let sources = RAPLicenceLocator.licences(for: info.contentID, besidePackage: package, fs: fs)
        guard let source = sources.first else { return [] }
        let destinationFolder = dataDirectory.licenceDirectory()
        let destination = destinationFolder.appendingPathComponent("\(info.contentID).rap")
        guard !fs.fileExists(atPath: destination.path) else { return [] }
        do {
            try fs.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
            try fs.writeData(try fs.readData(from: source), to: destination, options: .atomic)
        } catch {
            throw PackageInstallError.licenceCopyFailed(error.localizedDescription)
        }
        return [destination.lastPathComponent]
    }
}

// MARK: - Presentation

/// One line describing what an install put in place.
enum PackageInstallSummary {
    /// One installed package, in words. Updates and add-ons never get an
    /// entry of their own in OmniEmu or the emulator, so the text says where
    /// they went instead: into `gameTitle` (the library game with the
    /// package's title ID), or into a game not in the library yet.
    static func text(for outcome: PackageInstallOutcome, gameTitle: String? = nil, emulatorName: String = "RPCS3") -> String {
        let info = outcome.package
        let game = gameTitle ?? info.titleID.map { String(localized: "game \($0)") } ?? String(localized: "its game")
        var sentences = [installed(info, for: info.kind == .game ? gameTitle ?? info.titleID ?? info.contentID : game)]
        if !outcome.copiedLicences.isEmpty {
            sentences.append(String(localized: "Its licence was copied too."))
        }
        if info.kind != .game {
            sentences.append(String(localized: "It does not get its own entry in OmniEmu or \(emulatorName): it is used when you play \(game)."))
            if gameTitle == nil {
                sentences.append(String(localized: "That game is not in your library yet."))
            }
        }
        return sentences.joined(separator: " ")
    }

    private static func installed(_ info: PS3PackageInfo, for game: String) -> String {
        switch info.kind {
        case .update: String(localized: "Update for \(game) installed (\(info.contentID)).")
        case .additionalContent: String(localized: "Add-on content (DLC) for \(game) installed (\(info.contentID)).")
        case .game: String(localized: "Game \(game) installed; it is now in the library.")
        case .other: String(localized: "Content for \(game) installed (\(info.contentID)).")
        }
    }
}
