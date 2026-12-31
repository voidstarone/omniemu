import Clocks
import FileAccess
import XCTest
@testable import OmniEmu

final class LibraryVolumeTrackerTests: XCTestCase {
    private func game(_ path: String, bios: Bool = false) -> GameDefinition {
        GameDefinition(
            shortName: bios ? "biosname" : "gamename",
            title: "Title",
            year: nil,
            publisher: nil,
            systemKey: "mame:test",
            systemTitle: "Test",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: path),
            isBios: bios
        )
    }

    private static func descriptor(root: String, name: String, uuid: String? = nil, isNetwork: Bool = false) -> VolumeInspector.Descriptor {
        VolumeInspector.Descriptor(rootPath: root, name: name, uuid: uuid, isNetwork: isNetwork)
    }

    // MARK: - volumeRoot

    func testVolumeRootParsesVolumesPath() {
        XCTAssertEqual(LibraryVolumeTracker.volumeRoot("/Volumes/media/roms/mame"), "/Volumes/media")
        XCTAssertEqual(LibraryVolumeTracker.volumeRoot("/Volumes/media"), "/Volumes/media")
    }

    func testVolumeRootRejectsLocalPaths() {
        XCTAssertNil(LibraryVolumeTracker.volumeRoot("/Applications/PCSX2.app"))
        XCTAssertNil(LibraryVolumeTracker.volumeRoot("~/Documents/mame0289-arm64/roms"))
        XCTAssertNil(LibraryVolumeTracker.volumeRoot("/Volumes"))
    }

    // MARK: - referencedVolumeRoots

    func testReferencedVolumeRootsCollectsMediaAndArtwork() {
        let roots = LibraryVolumeTracker.referencedVolumeRoots(
            mediaDirectories: [
                MediaDirectoryConfig(path: "/Volumes/media/roms"),
                MediaDirectoryConfig(path: "/Volumes/media/snap"),
                MediaDirectoryConfig(path: "~/Documents/roms"),
            ],
            artworkDirectories: ["/Volumes/other/art"]
        )
        XCTAssertEqual(roots, ["/Volumes/media", "/Volumes/other"])
    }

    // MARK: - groupByVolume

    func testGroupByVolumeCountsGamesAndBios() {
        let classifier: @Sendable (URL) -> VolumeInspector.Descriptor? = { url in
            url.path.hasPrefix("/Volumes/media") ? Self.descriptor(root: "/Volumes/media", name: "media") : nil
        }
        let entries = [
            game("/Volumes/media/roms/a.zip"),
            game("/Volumes/media/roms/b.zip"),
            game("/Volumes/media/roms/bios.zip", bios: true),
            game("/Users/tlee/Documents/roms/local.zip"),
        ]
        let grouped = LibraryVolumeTracker.groupByVolume(entries, classifier: classifier)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped["/Volumes/media"]?.games, 2)
        XCTAssertEqual(grouped["/Volumes/media"]?.bios, 1)
    }

    // MARK: - missing

    func testMissingReportsUnmountedVolumes() {
        let media = LibraryVolume(name: "media", rootPath: "/Volumes/media", uuid: "UUID-1", isNetwork: false, gameCount: 10, biosCount: 2, lastSeen: Date())
        let other = LibraryVolume(name: "other", rootPath: "/Volumes/other", uuid: nil, isNetwork: true, gameCount: 3, biosCount: 0, lastSeen: Date())
        let missing = LibraryVolumeTracker.missing(
            [media, other],
            mountedRootPaths: ["/Volumes/media"],
            mountedUUIDs: ["UUID-1"]
        )
        XCTAssertEqual(missing.map(\.name), ["other"])
    }

    func testMissingCountsUuidRemountAsPresent() {
        let media = LibraryVolume(name: "media", rootPath: "/Volumes/media", uuid: "UUID-1", isNetwork: false, gameCount: 10, biosCount: 0, lastSeen: Date())
        // Remounted under a different name: root path gone, UUID present.
        let missing = LibraryVolumeTracker.missing(
            [media],
            mountedRootPaths: [],
            mountedUUIDs: ["UUID-1"]
        )
        XCTAssertTrue(missing.isEmpty)
    }

    // MARK: - missingPlaceholders

    func testPlaceholdersNameUnmountedUnrecordedVolumes() {
        let placeholders = LibraryVolumeTracker(paths: .fixture, fs: EmptyDisk(), clock: DateClockImpl()).missingPlaceholders(
            referencedRoots: ["/Volumes/media", "/Volumes/plugged"],
            entries: [
                game("/Volumes/media/roms/a.zip"),
                game("/Volumes/media/roms/b.zip"),
                game("/Volumes/media/roms/bios.zip", bios: true),
            ],
            mountedRootPaths: ["/Volumes/plugged"],
            recordedRoots: []
        )

        XCTAssertEqual(placeholders.count, 1)
        XCTAssertEqual(placeholders[0].name, "media")
        XCTAssertEqual(placeholders[0].rootPath, "/Volumes/media")
        XCTAssertEqual(placeholders[0].gameCount, 2)
        XCTAssertEqual(placeholders[0].biosCount, 1)
    }

    func testPlaceholdersSkipMountedAndRecordedVolumes() {
        let placeholders = LibraryVolumeTracker(paths: .fixture, fs: EmptyDisk(), clock: DateClockImpl()).missingPlaceholders(
            referencedRoots: ["/Volumes/media", "/Volumes/recorded"],
            entries: [],
            mountedRootPaths: ["/Volumes/media"],
            recordedRoots: ["/Volumes/recorded"]
        )
        XCTAssertTrue(placeholders.isEmpty)
    }

    // MARK: - stillMissing

    private func volume(_ root: String, name: String? = nil) -> LibraryVolume {
        LibraryVolume(name: name ?? URL(fileURLWithPath: root).lastPathComponent, rootPath: root, uuid: nil, isNetwork: true, gameCount: 5, biosCount: 0, lastSeen: Date())
    }

    func testStillMissingDropsVolumesMountedByShowTime() {
        let media = volume("/Volumes/media")
        // Mount completed while the app started: the prompt must not appear.
        let missing = LibraryVolumeTracker.stillMissing(
            [media],
            mountedRootPaths: ["/Volumes/media"],
            mediaDirectoryPaths: [],
            directoryExists: { _ in false }
        )
        XCTAssertTrue(missing.isEmpty)
    }

    func testStillMissingDropsVolumesWithReachableMediaDirectory() {
        let media = volume("/Volumes/media")
        // Share remounted under a new name, or a snapshot race: the media
        // directory exists on disk, so the volume is reachable right now.
        let missing = LibraryVolumeTracker.stillMissing(
            [media],
            mountedRootPaths: [],
            mediaDirectoryPaths: ["/Volumes/media/games/roms/ps2"],
            directoryExists: { $0 == "/Volumes/media/games/roms/ps2" }
        )
        XCTAssertTrue(missing.isEmpty)
    }

    func testStillMissingKeepsVolumesWithoutAnyLiveDirectory() {
        let media = volume("/Volumes/media")
        let missing = LibraryVolumeTracker.stillMissing(
            [media],
            mountedRootPaths: [],
            mediaDirectoryPaths: ["/Volumes/media/games/roms/ps2", "/Users/tlee/roms"],
            directoryExists: { _ in false }
        )
        XCTAssertEqual(missing.map(\.rootPath), ["/Volumes/media"])
    }

    func testStillMissingIgnoresOtherVolumesDirectories() {
        let media = volume("/Volumes/media")
        // A directory on a different volume must not mask the missing one.
        let missing = LibraryVolumeTracker.stillMissing(
            [media],
            mountedRootPaths: [],
            mediaDirectoryPaths: ["/Volumes/other/roms"],
            directoryExists: { _ in true }
        )
        XCTAssertEqual(missing.map(\.rootPath), ["/Volumes/media"])
    }

    // MARK: - refresh

    private final class FakeFS: FileSystem, @unchecked Sendable {
        var dirs: Set<String> = []
        var data: [String: Data] = [:]

        func addDir(_ path: String) { dirs.insert(path) }

        func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
            if dirs.contains(path) {
                isDirectory?.pointee = true
                return true
            }
            return data[path] != nil
        }

        func isExecutableFile(atPath path: String) -> Bool { false }

        func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
            []
        }

        func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
            dirs.insert(url.path)
        }

        func removeItem(at url: URL) throws {
            data.removeValue(forKey: url.path)
        }

        func readData(from url: URL) throws -> Data {
            guard let value = data[url.path] else { throw CocoaError(.fileReadNoSuchFile) }
            return value
        }

        func writeData(_ newData: Data, to url: URL, options: Data.WritingOptions) throws {
            data[url.path] = newData
        }
    }

    private func makeTracker(_ fs: FakeFS) -> LibraryVolumeTracker {
        LibraryVolumeTracker(
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            ),
            fs: fs, clock: DateClockImpl()
        )
    }

    func testVolumeRootIsReadFromTheTextAlone() {
        XCTAssertEqual(LibraryVolumeTracker.volumeRoot("/Volumes/gone/a//b.zip"), "/Volumes/gone")
        XCTAssertEqual(LibraryVolumeTracker.volumeRoot("/Volumes/gone/"), "/Volumes/gone")
    }

    /// Asking a share about its files can take forever.
    func testVolumesAreAskedAwayFromTheMainThread() async {
        let threads = AskedThreads()
        let survey = LibraryVolumeSurvey(
            disk: EmptyDisk(), classifier: { _ in threads.note(); return nil },
            makeTracker: { threads.note(); return LibraryVolumeTracker(paths: .fixture, fs: EmptyDisk(), clock: DateClockImpl()) }
        )
        await survey.refresh(from: [.fixture(shortName: "a", mediaPath: "/Volumes/media/a.zip")], referencedRoots: ["/Volumes/media"])
        XCTAssertEqual(threads.wereMain, [false, false])
    }

    func testRefreshPrunesUnreferencedAndKeepsDisconnected() throws {
        let fs = FakeFS()
        fs.addDir("/tmp/support")
        let tracker = makeTracker(fs)

        let classifier: @Sendable (URL) -> VolumeInspector.Descriptor? = { url in
            guard url.path.hasPrefix("/Volumes/media") else { return nil }
            return VolumeInspector.Descriptor(rootPath: "/Volumes/media", name: "media", uuid: "UUID-1", isNetwork: false)
        }

        // Seed: media (referenced) and stale (no longer referenced).
        let seeded: [LibraryVolume] = [
            LibraryVolume(name: "media", rootPath: "/Volumes/media", uuid: "UUID-1", isNetwork: false, gameCount: 10, biosCount: 1, lastSeen: .distantPast),
            LibraryVolume(name: "stale", rootPath: "/Volumes/stale", uuid: nil, isNetwork: false, gameCount: 4, biosCount: 0, lastSeen: .distantPast),
        ]
        try fs.writeData(JSONEncoder().encode(seeded), to: URL(fileURLWithPath: "/tmp/support/volumes.json"), options: .atomic)

        // Media is disconnected now: no entries from it, but still referenced.
        let reloaded = makeTracker(fs)
        reloaded.refresh(from: [], referencedRoots: ["/Volumes/media"], classifier: { _ in nil })

        let stored = try JSONDecoder().decode([LibraryVolume].self, from: fs.data["/tmp/support/volumes.json"]!)
        XCTAssertEqual(stored.map(\.rootPath), ["/Volumes/media"])
        XCTAssertEqual(stored.first?.gameCount, 10)
        XCTAssertEqual(stored.first?.biosCount, 1)
    }

    func testRefreshUpdatesCountsForConnectedVolumes() throws {
        let fs = FakeFS()
        fs.addDir("/tmp/support")
        let tracker = makeTracker(fs)

        let classifier: @Sendable (URL) -> VolumeInspector.Descriptor? = { url in
            url.path.hasPrefix("/Volumes/media")
                ? VolumeInspector.Descriptor(rootPath: "/Volumes/media", name: "media", uuid: "UUID-1", isNetwork: false)
                : nil
        }
        let entries = [
            game("/Volumes/media/roms/a.zip"),
            game("/Volumes/media/roms/b.zip"),
            game("/Volumes/media/roms/bios.zip", bios: true),
        ]
        tracker.refresh(from: entries, referencedRoots: ["/Volumes/media"], classifier: classifier)

        let stored = try JSONDecoder().decode([LibraryVolume].self, from: fs.data["/tmp/support/volumes.json"]!)
        XCTAssertEqual(stored.count, 1)
        XCTAssertEqual(stored[0].gameCount, 2)
        XCTAssertEqual(stored[0].biosCount, 1)
        XCTAssertEqual(stored[0].uuid, "UUID-1")
    }

    func testRefreshKeepsExistingOrderAndAppendsNewRootsSorted() throws {
        let fs = FakeFS()
        fs.addDir("/tmp/support")
        let seeded = [
            LibraryVolume(name: "old", rootPath: "/Volumes/zeta", uuid: nil, isNetwork: false, gameCount: 1, biosCount: 0, lastSeen: .distantPast),
        ]
        try fs.writeData(JSONEncoder().encode(seeded), to: URL(fileURLWithPath: "/tmp/support/volumes.json"), options: .atomic)
        let classifier: @Sendable (URL) -> VolumeInspector.Descriptor? = { url in
            let root = url.pathComponents.prefix(3).joined(separator: "/").replacingOccurrences(of: "//", with: "/")
            return VolumeInspector.Descriptor(rootPath: root, name: URL(fileURLWithPath: root).lastPathComponent, uuid: nil, isNetwork: false)
        }
        let entries = [
            game("/Volumes/zeta/a.zip"),
            game("/Volumes/mid/b.zip"),
            game("/Volumes/alpha/c.zip"),
        ]

        let tracker = makeTracker(fs)
        tracker.refresh(from: entries, referencedRoots: ["/Volumes/zeta", "/Volumes/mid", "/Volumes/alpha"], classifier: classifier)

        let stored = try JSONDecoder().decode([LibraryVolume].self, from: fs.data["/tmp/support/volumes.json"]!)
        XCTAssertEqual(stored.map(\.rootPath), ["/Volumes/zeta", "/Volumes/alpha", "/Volumes/mid"])
        XCTAssertEqual(stored[0].name, "zeta", "an existing record is updated in place")
        XCTAssertEqual(stored[0].gameCount, 1)
    }

    // MARK: - VolumeInspector.shouldTrack

    func testShouldTrackExternalAndNetworkVolumes() {
        XCTAssertFalse(VolumeInspector.shouldTrack(isInternal: true, isLocal: true))
        XCTAssertTrue(VolumeInspector.shouldTrack(isInternal: false, isLocal: true))
        XCTAssertTrue(VolumeInspector.shouldTrack(isInternal: false, isLocal: false))
        XCTAssertTrue(VolumeInspector.shouldTrack(isInternal: nil, isLocal: false), "SMB shares")
        XCTAssertFalse(VolumeInspector.shouldTrack(isInternal: nil, isLocal: true))
    }
}

private final class AskedThreads: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Bool] = []
    var wereMain: [Bool] { lock.withLock { answers } }
    func note() { lock.withLock { answers.append(Thread.isMainThread) } }
}

/// An empty disk with nothing mounted.
private struct EmptyDisk: FileSystem, VolumeListing {
    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool { false }
    func isExecutableFile(atPath path: String) -> Bool { false }
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] { [] }
    func readData(from url: URL) throws -> Data { throw CocoaError(.fileNoSuchFile) }
    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}
    func removeItem(at url: URL) throws {}
    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {}
    func mountedVolumeRoots() -> Set<String> { [] }
    func mountedNetworkRoots() -> Set<String> { [] }
    func mountedVolumes() -> [MountedVolume] { [] }
}
