import Clocks
import FileAccess
import XCTest
@testable import OmniEmu

/// A game whose volume is not connected says so and offers to connect it,
/// whatever the last scan thought.
@MainActor
final class MissingVolumeTests: XCTestCase {
    private final class RecordingLauncher: GameLauncher {
        var isRunning = false
        var launchedPID: Int32?
        var onTermination: (() -> Void)?
        var starts = true
        private(set) var launched: [String] = []
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
            launched.append(game.shortName)
            return starts
        }
        func terminate() {}
    }

    private final class FakeProvider: EmulatorProvider {
        let id = "fake"
        let displayName = "Fake"
        let launcher: GameLauncher
        init(launcher: GameLauncher) { self.launcher = launcher }
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) { completion([]) }
    }

    /// Answers when told to.
    private actor FakeVolumes: GameVolumeChecking {
        private var missing: MissingVolume?
        init(missing: MissingVolume?) { self.missing = missing }
        func set(_ volume: MissingVolume?) { missing = volume }
        func missingVolume(of file: URL) async -> MissingVolume? { missing }
    }

    private struct FakeConnector: ShareConnecting {
        let work: @Sendable (URL) async throws -> Void
        func connect(to share: URL) async throws { try await work(share) }
    }

    private final class FakeAlerts: MissingVolumeAlerting {
        var accepts = true
        private(set) var offers: [String] = []
        private(set) var told: [String] = []
        func offersToConnect(_ volume: MissingVolume, toPlay title: String) async -> Bool {
            offers.append(volume.name)
            return accepts
        }
        func tell(_ message: String, details: String) async { told.append("\(message)|\(details)") }
    }

    private let share = URL(string: "smb://user@server/media")!
    private var media: MissingVolume { MissingVolume(name: "media", rootPath: "/Volumes/media", shareURL: share) }

    private func game(_ name: String = "game", path: String = "/Volumes/media/game.zip", available: Bool = true) -> GameDefinition {
        var game = GameDefinition.fixture(shortName: name, emulatorID: "fake", mediaPath: path)
        game.available = available
        return game
    }

    private func service(_ launcher: GameLauncher, volumes: GameVolumeChecking) -> GameLaunchService {
        let fs = FakeFS()
        let paths = AppPaths.fixture
        let library = GameLibrary(
            providers: [FakeProvider(launcher: launcher)],
            favorites: FavoriteStore(paths: paths, fs: fs),
            infoOverrides: GameInfoOverridesStore(paths: paths, fs: fs),
            repository: JSONLibraryRepository(fileURL: paths.legacyLibraryCache, fs: fs),
            fs: fs
        )
        return GameLaunchService(library: library, volumes: volumes)
    }

    private func wait(until condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), line: line)
    }

    // MARK: - Launching

    func testMissingVolumeBlocksAGameTheLastScanFound() async {
        let launcher = RecordingLauncher()
        let volumes = FakeVolumes(missing: media)
        let service = service(launcher, volumes: volumes)
        var blocked: [BlockedLaunch] = []
        var failures = 0
        service.onVolumeMissing = { launch, _ in blocked.append(launch) }

        XCTAssertTrue(service.launch(game(), lightGuns: false, context: .desktop, onFailure: { failures += 1 }))
        XCTAssertTrue(service.isBusy)
        await wait { failures == 1 }
        XCTAssertEqual(blocked.map(\.volume), [media])
        XCTAssertEqual(launcher.launched, [])
        XCTAssertFalse(service.isBusy)

        await volumes.set(nil)
        blocked.first?.retry()
        await wait { launcher.launched == ["game"] }
        XCTAssertEqual(failures, 1)
    }

    func testReconnectedVolumeLaunchesAGameTheLastScanMissed() async {
        let launcher = RecordingLauncher()
        let service = service(launcher, volumes: FakeVolumes(missing: nil))
        var starts = 0
        service.launch(game(available: false), lightGuns: false, context: .cabinet) { starts += 1 }
        await wait { starts == 1 }
        XCTAssertEqual(launcher.launched, ["game"])
    }

    func testGameOnThisMacStartsAtOnce() {
        let launcher = RecordingLauncher()
        let service = service(launcher, volumes: FakeVolumes(missing: media))
        XCTAssertTrue(service.launch(game(path: "/roms/game.zip"), lightGuns: false, context: .desktop))
        XCTAssertEqual(launcher.launched, ["game"])
    }

    func testAnotherLaunchOrCancellingGivesTheFirstUp() async {
        let launcher = RecordingLauncher()
        let service = service(launcher, volumes: FakeVolumes(missing: nil))
        XCTAssertTrue(service.launch(game("first"), lightGuns: false, context: .desktop))
        XCTAssertFalse(service.launch(game("first"), lightGuns: false, context: .desktop), "already on its way")
        XCTAssertTrue(service.launch(game("second"), lightGuns: false, context: .desktop))
        await wait { !launcher.launched.isEmpty }
        XCTAssertEqual(launcher.launched, ["second"])

        service.launch(game("third"), lightGuns: false, context: .desktop)
        service.cancelPreparation()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(launcher.launched, ["second"])
    }

    func testTVHearsWhenTheEmulatorDoesNotStart() async {
        let launcher = RecordingLauncher()
        let service = service(launcher, volumes: FakeVolumes(missing: nil))
        let player = TVPlayer(launchService: service)
        player.play(game(), on: "10.0.0.2")
        XCTAssertEqual(player.state, .starting)
        await wait { player.state != .starting }
        guard case .failed = player.state else { return XCTFail("\(player.state)") }
    }

    // MARK: - Finding the volume

    func testVolumeIsLookedUpByMountAndNamedByTheRegistry() async throws {
        let fs = FakeFS()
        let record = LibraryVolume(
            name: "Media", rootPath: "/Volumes/media", uuid: nil, isNetwork: true, gameCount: 1, biosCount: 0,
            lastSeen: .distantPast, shareURL: share
        )
        try fs.writeData(
            JSONEncoder().encode([record]), to: AppPaths.fixture.supportDirectory.appendingPathComponent("volumes.json"), options: []
        )
        let check = GameVolumeCheckImpl(disk: fs) { LibraryVolumeTracker(paths: .fixture, fs: fs, clock: DateClockImpl()) }
        let known = await check.missingVolume(of: URL(fileURLWithPath: "/Volumes/media/a.zip"))
        XCTAssertEqual(known, MissingVolume(name: "Media", rootPath: "/Volumes/media", shareURL: share))
        let unknown = await check.missingVolume(of: URL(fileURLWithPath: "/Volumes/usb/a.zip"))
        XCTAssertEqual(unknown, MissingVolume(name: "usb", rootPath: "/Volumes/usb"))

        // Another share of the same server does not count.
        fs.volumes = [MountedVolume(rootPath: "/Volumes/games", uuid: nil)]
        let other = await check.missingVolume(of: URL(fileURLWithPath: "/Volumes/media/a.zip"))
        XCTAssertNotNil(other)
        fs.volumes = [MountedVolume(rootPath: "/Volumes/media", uuid: nil)]
        let mounted = await check.missingVolume(of: URL(fileURLWithPath: "/Volumes/media/a.zip"))
        XCTAssertNil(mounted)
    }

    func testRegistryKeepsTheAddressAndReadsOldFiles() throws {
        let fs = FakeFS()
        let old = #"[{"biosCount":0,"gameCount":2,"isNetwork":true,"lastSeen":0,"name":"media","rootPath":"\/Volumes\/media"}]"#
        fs.write(AppPaths.fixture.supportDirectory.appendingPathComponent("volumes.json").path, old)
        let tracker = LibraryVolumeTracker(paths: .fixture, fs: fs, clock: DateClockImpl())
        XCTAssertEqual(tracker.volume(at: "/Volumes/media")?.gameCount, 2)
        XCTAssertNil(tracker.volume(at: "/Volumes/media")?.shareURL)

        tracker.refresh(from: [game()], referencedRoots: ["/Volumes/media"]) { [share] _ in
            VolumeInspector.Descriptor(rootPath: "/Volumes/media", name: "media", uuid: nil, isNetwork: true, shareURL: share)
        }
        XCTAssertEqual(LibraryVolumeTracker(paths: .fixture, fs: fs, clock: DateClockImpl()).volume(at: "/Volumes/media")?.shareURL, share)
    }

    // MARK: - Connecting

    /// Runs the flow to its end and reports what came of it.
    private func outcome(
        of volume: MissingVolume, alerts: FakeAlerts, volumes: FakeVolumes, connect: @escaping @Sendable (URL) async throws -> Void
    ) async -> (retries: Int, rescans: Int) {
        var retries = 0, rescans = 0
        let flow = MissingVolumeFlow(alerts: alerts, connector: FakeConnector(work: connect), volumes: volumes) { rescans += 1 }
        flow.handle(BlockedLaunch(game: game(), volume: volume) { retries += 1 })
        try? await Task.sleep(for: .milliseconds(100))
        return (retries, rescans)
    }

    func testConnectingPlaysTheGameAndRescans() async {
        let alerts = FakeAlerts(), volumes = FakeVolumes(missing: media)
        let result = await outcome(of: media, alerts: alerts, volumes: volumes) { [share] in
            XCTAssertEqual($0, share)
            await volumes.set(nil)
        }
        XCTAssertEqual(result.retries, 1)
        XCTAssertEqual(result.rescans, 1)
        XCTAssertEqual(alerts.offers, ["media"])
        XCTAssertEqual(alerts.told, [])
    }

    func testDecliningCancellingAndFailingPlayNothing() async {
        let declined = FakeAlerts()
        declined.accepts = false
        var result = await outcome(of: media, alerts: declined, volumes: FakeVolumes(missing: media)) { _ in XCTFail("not asked for") }
        XCTAssertEqual(result.retries, 0)

        let cancelled = FakeAlerts()
        result = await outcome(of: media, alerts: cancelled, volumes: FakeVolumes(missing: media)) { _ in throw CancellationError() }
        XCTAssertEqual(result.retries, 0)
        XCTAssertEqual(cancelled.told, [])

        let failed = FakeAlerts()
        result = await outcome(of: media, alerts: failed, volumes: FakeVolumes(missing: media)) { _ in throw POSIXError(.EHOSTUNREACH) }
        XCTAssertEqual(result.retries, 0)
        XCTAssertEqual(failed.told.count, 1)
    }

    func testShareConnectedUnderAnotherNameIsExplained() async {
        let alerts = FakeAlerts()
        let result = await outcome(of: media, alerts: alerts, volumes: FakeVolumes(missing: media)) { _ in }
        XCTAssertEqual(result.retries, 0)
        XCTAssertEqual(alerts.told, ["\(MissingVolumeText.title)|\(MissingVolumeText.elsewhere(media))"])
    }

    func testVolumeWithoutAnAddressIsOnlyExplained() async {
        let alerts = FakeAlerts()
        let drive = MissingVolume(name: "usb", rootPath: "/Volumes/usb")
        let result = await outcome(of: drive, alerts: alerts, volumes: FakeVolumes(missing: drive)) { _ in XCTFail("no address") }
        XCTAssertEqual(result.retries, 0)
        XCTAssertEqual(alerts.offers, [])
        XCTAssertEqual(alerts.told.count, 1)
    }

    func testNetFSAnswersBecomeErrors() {
        XCTAssertNil(NetFSShareConnectorImpl.error(for: 0))
        XCTAssertNil(NetFSShareConnectorImpl.error(for: EEXIST), "connected already")
        XCTAssertTrue(NetFSShareConnectorImpl.error(for: ECANCELED) is CancellationError)
        XCTAssertTrue(NetFSShareConnectorImpl.error(for: -128) is CancellationError)
        XCTAssertEqual((NetFSShareConnectorImpl.error(for: EHOSTUNREACH) as NSError?)?.domain, NSPOSIXErrorDomain)
        XCTAssertEqual((NetFSShareConnectorImpl.error(for: -6600) as NSError?)?.domain, NSOSStatusErrorDomain)
    }
}
