import CryptoKit
import FileAccess
import XCTest
@testable import OmniEmu

/// New builds of our cores without a new OmniEmu.
@MainActor
final class CoreUpdateTests: XCTestCase {
    /// Made by Scripts/list-core.sh with a key for this test alone.
    private let publicKey = Data(base64Encoded: "KgHAW88CykasqE1QvsBblwBLD7j1z9S4Wxa82YRtdkQ=")!
    private let signature = "nvL3mUKFkgrS1JUC4j1MSGR1MrpPf7RQH2un02Xn+ZBkGz8Af2j6GCRZ4QEfpC5AyCvFChKUhxtASViMELPJCQ=="
    private let list = "ewogImNvcmVzIjogWwogIHsKICAgIm5hbWUiOiAibXVwZW42NHBsdXNfbmV4dCIsCiAgICJidWlsZCI6IDEsCiAgICJzaGEyNTYiOiAiY2VhMTEyZTMwNWUxOTUzM2RiMDc1MTAyNGNkZWM4NmI0YjRiOTI3MGVjMTA4Y2YzMjBlMzczNmU4MjFjY2U2ZCIsCiAgICJzaXplIjogMTI4NzAzOCwKICAgIm5lZWRzQXBwIjogIjAuNSIKICB9CiBdCn0="

    private func envelope(list: String, signature: String) -> Data {
        Data(#"{"list": "\#(list)", "signature": "\#(signature)"}"#.utf8)
    }

    func testReadsTheListTheScriptSigns() throws {
        let reader = SignedCoreBuildListReader(publicKey: publicKey)
        let entry = try XCTUnwrap(reader.list(in: envelope(list: list, signature: signature))?.cores.first)
        XCTAssertEqual(entry.name, "mupen64plus_next")
        XCTAssertEqual(entry.build, 1)
        XCTAssertEqual(entry.needsApp, "0.5")
    }

    func testRefusesAListThatIsNotOurs() {
        let reader = SignedCoreBuildListReader(publicKey: publicKey)
        let other = Data(#"{"cores": []}"#.utf8).base64EncodedString()
        XCTAssertNil(reader.list(in: envelope(list: other, signature: signature)))
        XCTAssertNil(reader.list(in: envelope(list: list, signature: Data(count: 64).base64EncodedString())))
        XCTAssertNil(reader.list(in: Data("<html>".utf8)))
        let stranger = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        XCTAssertNil(SignedCoreBuildListReader(publicKey: stranger).list(in: envelope(list: list, signature: signature)))
        XCTAssertNil(SignedCoreBuildListReader(publicKey: Data()).list(in: envelope(list: list, signature: signature)))
    }

    // MARK: - Which build

    private let fs = FakeFS(strict: true)
    private var directory = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        directory = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try fs.removeItem(at: directory)
    }

    /// A download is the text of its address, so each build has its own checksum.
    private nonisolated static func sha256(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func build(_ number: Int) -> LibretroCoreBuild {
        let url = LibretroCoreBuild.core("own", build: number, sha256: "", size: 1).download.url
        return .core("own", build: number, sha256: Self.sha256(url), size: 1)
    }

    private func core(pinned: Int) -> LibretroCoreID {
        LibretroCoreID(name: "own", displayName: "Own", credit: LibretroCoreID.nestopia.credit, release: build(pinned), source: .init(name: "Ours", website: "", downloads: ""))
    }

    /// One that OmniEmu fetches from libretro.
    private let libretros = LibretroCoreID(name: "own", displayName: "Own", credit: LibretroCoreID.nestopia.credit)

    private func entry(_ number: Int, needsApp: String? = nil) -> CoreBuildList.Entry {
        .init(name: "own", build: number, sha256: build(number).download.sha256, size: 1, needsApp: needsApp)
    }

    func testTakesTheNewestBuildThisOmniEmuCanUse() {
        let catalog = makeCatalog(app: "0.9")
        let own = core(pinned: 2)
        XCTAssertEqual(catalog.newestBuild(of: own), build(2))
        catalog.take(CoreBuildList(cores: [entry(1), entry(4, needsApp: "0.9"), entry(3), entry(5, needsApp: "0.10")]))
        XCTAssertEqual(catalog.newestBuild(of: own), build(4))
        catalog.take(CoreBuildList(cores: [entry(1)]))
        XCTAssertEqual(catalog.newestBuild(of: own), build(2), "an old list takes nothing back")
    }

    func testABuildOfOursReplacesAnyCoreButOneTheUserMustBring() {
        let catalog = makeCatalog(app: "1.0")
        XCTAssertNil(catalog.newestBuild(of: .nestopia))
        catalog.take(CoreBuildList(cores: [
            .init(name: "nestopia", build: 1, sha256: "", size: 1, hasLibraries: true), .init(name: "shadps4", build: 1, sha256: "", size: 1),
        ]))
        XCTAssertEqual(catalog.newestBuild(of: .nestopia)?.number, 1)
        XCTAssertEqual(catalog.newestBuild(of: .nestopia)?.librariesFolder, "nestopia_libretro_libs")
        XCTAssertNil(catalog.newestBuild(of: .shadPS4))
    }

    func testABuildForAnotherMacIsNotTaken() {
        let list = CoreBuildList(cores: [.init(name: "nestopia", build: 1, sha256: "", size: 1, needsMacOS: "15.0")])
        for (macOS, isAppleSilicon, fits) in [("14.6.1", true, false), ("15.0.0", true, true), ("26.1.0", true, true), ("26.1.0", false, false)] {
            let catalog = makeCatalog(app: "1.0", macOS: macOS, isAppleSilicon: isAppleSilicon)
            catalog.take(list)
            XCTAssertEqual(catalog.newestBuild(of: .nestopia) != nil, fits, macOS)
        }
    }

    private func makeCatalog(app: String, macOS: String = "14.0.0", isAppleSilicon: Bool = true) -> CoreBuildCatalogImpl {
        CoreBuildCatalogImpl(host: CoreHost(app: DottedVersion(app), macOS: DottedVersion(macOS), isAppleSilicon: isAppleSilicon))
    }

    // MARK: - Updating

    private struct Downloader: FileDownloading {
        let fs: FileSystem

        func download(_ url: URL, to destination: URL) async -> HTTPResponse {
            do {
                try fs.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fs.writeData(Data(url.absoluteString.utf8), to: destination, options: [])
                return .ok(Data())
            } catch { return .failed(error.localizedDescription) }
        }
    }

    /// The core is a copy of the zip.
    private struct Extractor: ZipExtracting {
        let fs: FileSystem

        func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
            let file = directory.appendingPathComponent(member)
            try fs.writeData(try fs.readData(from: archive), to: file, options: [])
            return file
        }
    }

    private struct List: CoreBuildListFetching {
        let list: CoreBuildList?
        func fetch() async -> CoreBuildList? { list }
    }

    private final class Activity: PlayActivity {
        var isPlaying = false
        private(set) var waiting: [() -> Void] = []

        func whenNoGameRuns(_ work: @escaping () -> Void) {
            if isPlaying { waiting.append(work) } else { work() }
        }

        func endGame() {
            isPlaying = false
            waiting.forEach { $0() }
            waiting = []
        }
    }

    private func makeStore(_ builds: CoreBuildKnowing, timing: CoreReplacementTiming = CoreReplacementTimingImpl()) -> LibretroCoreStoreImpl {
        LibretroCoreStoreImpl(
            directory: directory, systemDirectory: directory, files: fs,
            downloader: Downloader(fs: fs), extractor: Extractor(fs: fs), builds: builds, timing: timing
        )
    }

    private func makeUpdater(
        _ cores: [LibretroCoreID], list: CoreBuildList?, automatic: Bool = true
    ) -> (updater: CoreUpdaterImpl, store: LibretroCoreStoreImpl) {
        let catalog = makeCatalog(app: "1.0"), timing = CoreReplacementTimingImpl()
        let store = makeStore(catalog, timing: timing)
        return (CoreUpdaterImpl(
            cores: cores, list: List(list: list), catalog: catalog, timing: timing, clock: ContinuousClock(),
            stores: { [store] }, checksAutomatically: { automatic }
        ), store)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    private func installed() throws -> String {
        String(decoding: try fs.readData(from: directory.appendingPathComponent("own_libretro.dylib")), as: UTF8.self)
    }

    private func installPinned(_ core: LibretroCoreID) async throws {
        let store = makeStore(PinnedCoreBuildsImpl())
        store.install(core)
        try await waitUntil { !store.isInstalling(core) }
        XCTAssertNil(store.failure(of: core))
    }

    func testUpdatesAnInstalledCoreAndKeepsItWithoutTheList() async throws {
        let own = core(pinned: 1)
        try await installPinned(own)
        let (updater, store) = makeUpdater([own], list: CoreBuildList(cores: [entry(2)]))
        await updater.update()
        try await waitUntil { !store.isInstalling(own) }
        XCTAssertEqual(try installed(), build(2).download.url.absoluteString)

        // The next start has no list yet, or no connection.
        let offline = makeStore(PinnedCoreBuildsImpl())
        XCTAssertFalse(offline.isOutdated(own))
        offline.install(own)
        XCTAssertFalse(offline.isInstalling(own))
    }

    func testTheOldBuildPlaysUntilTheNewOneIsThere() async throws {
        let own = core(pinned: 1)
        try await installPinned(own)
        let activity = Activity()
        activity.isPlaying = true
        let (updater, store) = makeUpdater([own], list: CoreBuildList(cores: [entry(2)]))
        updater.start(respecting: activity)
        try await waitUntil { !activity.waiting.isEmpty }
        XCTAssertFalse(store.isOutdated(own))
        XCTAssertEqual(try installed(), build(1).download.url.absoluteString)
        activity.endGame()
        try await waitUntil { !store.isInstalling(own) }
        XCTAssertEqual(try installed(), build(2).download.url.absoluteString)
    }

    func testFetchesNoCoreThatIsNotInstalledAndLeavesTheUsersOwn() async throws {
        let own = core(pinned: 1)
        let (updater, store) = makeUpdater([own], list: CoreBuildList(cores: [entry(2)]))
        await updater.update()
        XCTAssertFalse(store.isInstalling(own))
        try fs.writeData(Data("mine".utf8), to: directory.appendingPathComponent(own.fileName), options: [])
        await updater.update()
        XCTAssertFalse(store.isInstalling(own))
        XCTAssertEqual(try installed(), "mine")
    }

    func testReplacesACoreFromLibretroAndKeepsACopy() async throws {
        try await installPinned(libretros)
        let old = try installed()
        XCTAssertTrue(old.contains("buildbot.libretro.com"))
        let (updater, store) = makeUpdater([libretros], list: CoreBuildList(cores: [entry(1)]))
        await updater.update()
        try await waitUntil { !store.isInstalling(libretros) }
        XCTAssertNil(store.failure(of: libretros))
        XCTAssertEqual(try installed(), build(1).download.url.absoluteString)
        let copy = directory.appendingPathComponent("Replaced/own_libretro.dylib")
        XCTAssertEqual(String(decoding: try fs.readData(from: copy), as: UTF8.self), old)

        // Offline from the next start on, it stays; a newer one replaces it.
        let offline = makeStore(PinnedCoreBuildsImpl())
        offline.install(libretros)
        XCTAssertFalse(offline.isInstalling(libretros))
        let (next, nextStore) = makeUpdater([libretros], list: CoreBuildList(cores: [entry(1), entry(2)]))
        await next.update()
        try await waitUntil { !nextStore.isInstalling(libretros) }
        XCTAssertEqual(try installed(), build(2).download.url.absoluteString)
        XCTAssertEqual(String(decoding: try fs.readData(from: copy), as: UTF8.self), old, "our own builds are not kept")

        // Deleted while offline, it comes from libretro again, and is then updated anew.
        try fs.removeItem(at: directory.appendingPathComponent("own_libretro.dylib"))
        try await installPinned(libretros)
        XCTAssertEqual(CoreBuildNotes(directory: directory, files: fs).number(of: libretros), 0)
    }

    func testANewInstallationGetsTheNewestBuild() async throws {
        let own = core(pinned: 1)
        let (updater, store) = makeUpdater([own], list: CoreBuildList(cores: [entry(3)]))
        await updater.update()
        store.install(own)
        try await waitUntil { !store.isInstalling(own) }
        XCTAssertEqual(try installed(), build(3).download.url.absoluteString)
    }

    func testDoesNotLookByItselfWhenTheUserTurnedThatOff() async throws {
        let own = core(pinned: 1)
        try await installPinned(own)
        let (updater, store) = makeUpdater([own], list: CoreBuildList(cores: [entry(2)]), automatic: false)
        updater.start(respecting: Activity())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(store.isInstalling(own))
        XCTAssertEqual(try installed(), build(1).download.url.absoluteString)
        updater.check()
        try await waitUntil { (try? installed()) == build(2).download.url.absoluteString }
    }

    func testReadsTheNotesOfOlderVersions() throws {
        let own = core(pinned: 2), notes = CoreBuildNotes(directory: directory, files: fs)
        let file = directory.appendingPathComponent("own_libretro.build")
        XCTAssertNil(notes.number(of: own))
        try fs.writeData(Data(build(2).download.sha256.utf8), to: file, options: [])
        XCTAssertEqual(notes.number(of: own), 2)
        try fs.writeData(Data(build(1).download.sha256.utf8), to: file, options: [])
        XCTAssertEqual(notes.number(of: own), 0)
        try notes.write(build(7), for: own)
        XCTAssertEqual(notes.number(of: own), 7)
    }
}
