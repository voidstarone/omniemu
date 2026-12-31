import Clocks
import os
import XCTest
@testable import OmniEmu

/// Synthetic PS3 .pkg headers: magic, metadata offset/count, content ID at
/// 0x30, then (id, size, value) metadata records, all big-endian.
enum PS3PackageBytes {
    static func header(contentID: String, contentType: UInt32?, flags: UInt32? = nil, magic: [UInt8] = [0x7F, 0x50, 0x4B, 0x47]) -> Data {
        var bytes = [UInt8](repeating: 0, count: 0xC0)
        bytes.replaceSubrange(0 ..< 4, with: magic)
        bytes.replaceSubrange(4 ..< 8, with: [0x80, 0x00, 0x00, 0x01])
        var records: [UInt8] = be32(1) + be32(4) + be32(2) // DRM type
        if let contentType { records += be32(2) + be32(4) + be32(contentType) }
        if let flags { records += be32(3) + be32(4) + be32(flags) }
        records += be32(4) + be32(8) + [UInt8](repeating: 0, count: 8) // size
        let count = 2 + (contentType == nil ? 0 : 1) + (flags == nil ? 0 : 1)
        bytes.replaceSubrange(0x08 ..< 0x0C, with: be32(0xC0))
        bytes.replaceSubrange(0x0C ..< 0x10, with: be32(UInt32(count)))
        let id = Array(contentID.utf8)
        bytes.replaceSubrange(0x30 ..< 0x30 + id.count, with: id)
        return Data(bytes + records + [UInt8](repeating: 0xAB, count: 64))
    }

    private static func be32(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }
}

final class PS3PackageReaderTests: XCTestCase {
    func testReadsAddOnContentHeader() {
        let info = PS3PackageReader.read(PS3PackageBytes.header(contentID: "EP9000-BCES00001_00-RFOMMAPPACK00001", contentType: 4, flags: 8))

        XCTAssertEqual(info?.contentID, "EP9000-BCES00001_00-RFOMMAPPACK00001")
        XCTAssertEqual(info?.titleID, "BCES00001")
        XCTAssertEqual(info?.contentType, 4)
        XCTAssertEqual(info?.kind, .additionalContent)
    }

    func testTellsGamesFromUpdatesAndOtherContent() {
        let game = PS3PackageReader.read(PS3PackageBytes.header(contentID: "UP0001-NPUB30394_00-BEYONDGOODEVILHD", contentType: 5))
        let update = PS3PackageReader.read(PS3PackageBytes.header(contentID: "UP9000-BCUS98132_00-HEAVENLYSWORDP01", contentType: 4, flags: 0x1E))
        let theme = PS3PackageReader.read(PS3PackageBytes.header(contentID: "EP9000-NPEA00001_00-THEME0000000001", contentType: 9))
        let bare = PS3PackageReader.read(PS3PackageBytes.header(contentID: "EP9000-NPEA00001_00-NOMETADATA00000", contentType: nil))

        XCTAssertEqual(game?.kind, .game)
        XCTAssertEqual(game?.titleID, "NPUB30394")
        XCTAssertEqual(update?.kind, .update)
        XCTAssertEqual(theme?.kind, .other)
        XCTAssertEqual(bare?.kind, .other)
    }

    /// Games ship data archives named *.pkg (Time Crisis Razing Storm's
    /// BootPack/data.pkg); without the magic they are not packages.
    func testRejectsFilesWithoutThePackageMagic() {
        XCTAssertNil(PS3PackageReader.read(PS3PackageBytes.header(contentID: "EP9000-BCES00001_00-X", contentType: 4, magic: [0x50, 0x41, 0x43, 0x4B])))
        XCTAssertNil(PS3PackageReader.read(Data([0x7F, 0x50, 0x4B, 0x47])))
        XCTAssertNil(PS3PackageReader.read(Data()))
    }

    func testReadsTheHeaderFromAFile() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("pkg-\(UUID().uuidString).pkg")
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(PS3PackageBytes.header(contentID: "EP9000-BCES00001_00-RFOMMAPPACK00002", contentType: 4), to: url, options: [])

        XCTAssertEqual(PS3PackageReader.read(contentsOf: url, on: RealDisk.files)?.contentID, "EP9000-BCES00001_00-RFOMMAPPACK00002")
        XCTAssertNil(PS3PackageReader.read(contentsOf: url.appendingPathExtension("missing"), on: RealDisk.files))
    }
}

/// Passes only while someone waits on it.
final class SimulatedClock: WaitingClock {
    private let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000_000))

    var now: Date { time.withLock { $0 } }
    func sleep(for seconds: TimeInterval) { time.withLock { $0 += seconds } }
}

final class SupervisedProcessTests: XCTestCase {
    private final class Child: StoppableProcess {
        let clock: SimulatedClock
        /// Seconds from being asked to being gone; nil for never.
        let quitsAfter: TimeInterval?
        private var askedAt: Date?
        private(set) var isKilled = false, isWaitedFor = false

        init(clock: SimulatedClock, quitsAfter: TimeInterval?) {
            self.clock = clock
            self.quitsAfter = quitsAfter
        }

        var isRunning: Bool {
            guard !isKilled, let askedAt, let quitsAfter else { return !isKilled }
            return clock.now.timeIntervalSince(askedAt) < quitsAfter
        }

        func terminate() { askedAt = clock.now }
        func kill() { isKilled = true }
        func waitUntilExit() { isWaitedFor = true }
    }

    func testOnlyAProcessThatDoesNotQuitIsKilled() {
        for (seconds, isKilled) in [(1.0, false), (4.5, false), (6, true), (nil, true)] as [(TimeInterval?, Bool)] {
            let clock = SimulatedClock(), start = clock.now
            let child = Child(clock: clock, quitsAfter: seconds)
            SupervisedProcessImpl(child, clock: clock).stop()
            XCTAssertEqual(child.isKilled, isKilled)
            XCTAssertTrue(child.isWaitedFor)
            XCTAssertLessThan(clock.now.timeIntervalSince(start), 5.2)
        }
    }
}

// MARK: - Installer

private final class FakeProcess: SupervisedProcess, @unchecked Sendable {
    private let lock = NSLock()
    private var running: Bool
    private(set) var stopped = false

    init(running: Bool) {
        self.running = running
    }

    var isRunning: Bool { lock.withLock { running } }

    func stop() {
        lock.withLock {
            running = false
            stopped = true
        }
    }
}

private final class FakeLauncher: SupervisedProcessLaunching, @unchecked Sendable {
    let process: FakeProcess
    private(set) var launches: [(executable: String, arguments: [String])] = []

    init(process: FakeProcess) {
        self.process = process
    }

    func launch(executable: String, arguments: [String]) throws -> SupervisedProcess {
        launches.append((executable, arguments))
        return process
    }
}

private struct FakeLog: RPCS3LogSource {
    let text: String?
    func text(writtenSince launch: Date) -> String? { text }
}

final class RPCS3PackageInstallerTests: XCTestCase {
    private var root: URL!
    private let contentID = "EP9000-BCES00001_00-RFOMMAPPACK00001"

    override func setUpWithError() throws {
        root = RealDisk.files.temporaryDirectory
            .appendingPathComponent("RPCS3PackageInstallerTests-\(UUID().uuidString)", isDirectory: true)
        try RealDisk.files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? RealDisk.files.removeItem(at: root)
    }

    private func write(_ relative: String, _ data: Data = Data([1, 2, 3])) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try RealDisk.files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RealDisk.files.writeData(data, to: url, options: [])
        return url
    }

    private var dataDirectory: RPCS3DataDirectory {
        RPCS3DataDirectory(root: root.appendingPathComponent("rpcs3"), logFile: root.appendingPathComponent("RPCS3.log"))
    }

    /// Time that passes only by sleeping.
    private let clock = SimulatedClock()

    private func installer(log: String?, running: Bool = true, timeout: TimeInterval = 5) -> (RPCS3PackageInstallerImpl, FakeLauncher) {
        let launcher = FakeLauncher(process: FakeProcess(running: running))
        let installer = RPCS3PackageInstallerImpl(
            executable: "/Applications/rpcs3.app/Contents/MacOS/rpcs3",
            dataDirectory: dataDirectory,
            fs: RealDisk.files,
            launcher: launcher,
            log: FakeLog(text: log),
            timeout: timeout,
            pollInterval: 0.01,
            clock: clock,
            readPackage: { PS3PackageReader.read(contentsOf: $0, on: RealDisk.files) }
        )
        return (installer, launcher)
    }

    func testDataDirectoryDefaultsToTheMacOSLocations() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let directory = RPCS3DataDirectory.macOSDefault(home: home)

        XCTAssertEqual(directory.installedGamesDirectory.path, "/Users/someone/Library/Application Support/rpcs3/dev_hdd0/game")
        XCTAssertEqual(directory.licenceDirectory().path, "/Users/someone/Library/Application Support/rpcs3/dev_hdd0/home/00000001/exdata")
        XCTAssertEqual(directory.logFile.path, "/Users/someone/Library/Caches/rpcs3/RPCS3.log")
    }

    func testFindsLicencesByContentIDBesideThePackageOrInExdata() throws {
        let package = try write("DLC/whoNh.pkg")
        let inExdata = try write("DLC/exdata/\(contentID).rap")
        let beside = try write("DLC/\(contentID.lowercased()).RAP")
        _ = try write("DLC/exdata/EP9000-BCES00001_00-RFOMMAPPACK00002.rap")
        _ = try write("elsewhere/\(contentID).rap")

        let found = RAPLicenceLocator.licences(for: contentID, besidePackage: package, fs: RealDisk.files)

        XCTAssertEqual(Set(found.map(\.standardizedFileURL)), [inExdata.standardizedFileURL, beside.standardizedFileURL])
    }

    func testSuccessfulInstallRunsInstallpkgStopsRPCS3AndCopiesTheLicence() throws {
        let package = try write("DLC/whoNh.pkg", PS3PackageBytes.header(contentID: contentID, contentType: 4, flags: 8))
        let rap = Data((0 ..< 16).map { UInt8($0) })
        _ = try write("DLC/exdata/\(contentID).rap", rap)
        let (installer, launcher) = installer(log: "GUI: About to install packages:\nGUI: Successfully installed \(package.path) (title_id=BCES00001)")

        let outcome = try installer.install(package)

        XCTAssertEqual(launcher.launches.count, 1)
        XCTAssertEqual(launcher.launches.first?.arguments, ["--installpkg", package.path])
        XCTAssertFalse(launcher.launches.first?.arguments.contains("--no-gui") ?? true)
        XCTAssertTrue(launcher.process.stopped)
        XCTAssertEqual(outcome.package.kind, .additionalContent)
        XCTAssertEqual(outcome.copiedLicences, ["\(contentID).rap"])
        let copied = dataDirectory.licenceDirectory().appendingPathComponent("\(contentID).rap")
        XCTAssertEqual(try RealDisk.files.readData(from: copied), rap)
        XCTAssertEqual(
            PackageInstallSummary.text(for: outcome, gameTitle: "Resistance: Fall of Man"),
            "Add-on content (DLC) for Resistance: Fall of Man installed (\(contentID)). Its license was copied too."
                + " It does not get its own entry in OmniEmu or RPCS3: it is used when you play Resistance: Fall of Man."
        )
        XCTAssertTrue(
            PackageInstallSummary.text(for: outcome).hasSuffix("That game is not in your library yet."),
            "without a library game the text says so"
        )

        // A second install leaves the licence already there alone.
        XCTAssertEqual(try installer.install(package).copiedLicences, [])
    }

    func testReportedFailureEarlyExitTimeoutAndNonPackagesThrow() throws {
        let package = try write("game.pkg", PS3PackageBytes.header(contentID: contentID, contentType: 5))
        let dataFile = try write("USRDIR/game1/BootPack/data.pkg", Data(repeating: 0x42, count: 256))

        XCTAssertThrowsError(try installer(log: "GUI: Failed to install \(package.path)").0.install(package)) {
            XCTAssertEqual($0 as? PackageInstallError, .installFailed("game.pkg"))
        }
        XCTAssertThrowsError(try installer(log: nil, running: false).0.install(package)) {
            XCTAssertEqual($0 as? PackageInstallError, .closedEarly("game.pkg"))
        }
        XCTAssertThrowsError(try installer(log: "still going", timeout: 0.05).0.install(package)) {
            XCTAssertEqual($0 as? PackageInstallError, .timedOut("game.pkg"))
        }
        let (rejecting, launcher) = installer(log: nil)
        XCTAssertThrowsError(try rejecting.install(dataFile)) {
            XCTAssertEqual($0 as? PackageInstallError, .notAPackage("data.pkg"))
        }
        XCTAssertTrue(launcher.launches.isEmpty)
    }

    func testInstallLogOnlyCountsSuccessForThisPackage() {
        let package = URL(fileURLWithPath: "/games/a.pkg")
        XCTAssertEqual(RPCS3InstallLog.result(in: "Successfully installed /games/a.pkg (title_id=X)", package: package), .succeeded)
        XCTAssertNil(RPCS3InstallLog.result(in: "Successfully installed /games/b.pkg", package: package))
        XCTAssertEqual(RPCS3InstallLog.result(in: "Failed to install /games/a.pkg", package: package), .failed)
        XCTAssertNil(RPCS3InstallLog.result(in: "Installing translation", package: package))
    }
}

// MARK: - Import rule

final class RPCS3ImportRuleTests: XCTestCase {
    func testRPCS3InstallsPackagesAndListsDiscsAndFolders() {
        let rpcs3 = BackendID.rpcs3
        XCTAssertEqual(EmulatorProviderFactory.importAction(for: URL(fileURLWithPath: "/d/x.PKG"), isDirectory: false, emulatorID: rpcs3), .install)
        XCTAssertEqual(EmulatorProviderFactory.importAction(for: URL(fileURLWithPath: "/d/x.iso"), isDirectory: false, emulatorID: rpcs3), .add)
        XCTAssertEqual(EmulatorProviderFactory.importAction(for: URL(fileURLWithPath: "/d/BLUS30001"), isDirectory: true, emulatorID: rpcs3), .add)
        XCTAssertNil(EmulatorProviderFactory.importAction(for: URL(fileURLWithPath: "/d/x.pkg"), isDirectory: false, emulatorID: BackendID.pcsx2))
        XCTAssertTrue(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/d/x.pkg"), isDirectory: false, emulatorID: rpcs3))
    }

    func testPackagesFormTheirOwnInstallBatch() {
        let pkg = URL(fileURLWithPath: "/d/dlc.pkg")
        let iso = URL(fileURLWithPath: "/d/game.iso")
        let plan = ManualImportPlan(urls: [pkg, iso]) { url in
            let action = EmulatorProviderFactory.importAction(for: url, isDirectory: false, emulatorID: BackendID.rpcs3)
            return action.map { [ManualImportPlan.Emulator(id: BackendID.rpcs3, displayName: "RPCS3", action: $0)] } ?? []
        }

        XCTAssertEqual(plan.batches.count, 2)
        XCTAssertEqual(plan.batches.first { $0.installs }?.urls, [pkg])
        XCTAssertEqual(plan.batches.first { !$0.installs }?.urls, [iso])
    }
}
