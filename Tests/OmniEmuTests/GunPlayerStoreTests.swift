import XCTest
@testable import OmniEmu

/// In-memory files that count writes and can be told to fail.
private final class RecordingFileSystem: FileSystem, @unchecked Sendable {
    struct Failure: Error {}

    var files: [URL: Data] = [:]
    private(set) var writeCount = 0
    private(set) var removed: [URL] = []
    var failWrites = false
    var failRemoves = false

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        files.keys.contains { $0.path == path }
    }

    func isExecutableFile(atPath path: String) -> Bool { false }

    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?,
                             options: FileManager.DirectoryEnumerationOptions) throws -> [URL] { [] }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {}

    func removeItem(at url: URL) throws {
        if failRemoves { throw Failure() }
        files.removeValue(forKey: url)
        removed.append(url)
    }

    func readData(from url: URL) throws -> Data {
        guard let data = files[url] else { throw Failure() }
        return data
    }

    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        if failWrites { throw Failure() }
        writeCount += 1
        files[url] = data
    }
}

/// Collects store log lines; the store's log closure is @Sendable.
private final class LogSink: @unchecked Sendable {
    var lines: [String] = []
}

final class GunPlayerStoreTests: XCTestCase {
    private let directory = URL(fileURLWithPath: "/support")
    private var fileURL: URL { directory.appendingPathComponent("gun-players.json") }
    private var fileSystem: RecordingFileSystem!
    private var sink: LogSink!
    private var logs: [String] { sink.lines }

    override func setUp() {
        super.setUp()
        fileSystem = RecordingFileSystem()
        sink = LogSink()
    }

    private func makeStore() -> GunPlayerStore {
        GunPlayerStore(directory: directory, fileSystem: fileSystem, log: { [sink] in sink?.lines.append($0) })
    }

    func testRoundTripsAssignments() {
        let store = makeStore()
        XCTAssertEqual(store.load(), [:])
        store.save([0x5750: 2, 0x5751: 1])
        XCTAssertEqual(store.load(), [0x5750: 2, 0x5751: 1])
        XCTAssertTrue(logs.isEmpty)
    }

    /// Regression: saving an empty map returned early, so stored
    /// assignments could never be cleared.
    func testSavingEmptyMapClearsTheStore() {
        let store = makeStore()
        store.save([0x5750: 2])
        store.save([:])
        XCTAssertEqual(fileSystem.removed, [fileURL])
        XCTAssertEqual(store.load(), [:])
        XCTAssertTrue(logs.isEmpty)
    }

    func testSavingEmptyMapWithoutAFileDoesNothing() {
        makeStore().save([:])
        XCTAssertTrue(fileSystem.removed.isEmpty)
        XCTAssertEqual(fileSystem.writeCount, 0)
        XCTAssertTrue(logs.isEmpty)
    }

    /// Regression: I/O errors were swallowed with `try?`.
    func testWriteFailureIsLogged() {
        fileSystem.failWrites = true
        makeStore().save([0x5750: 1])
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs[0].contains("cannot save"), logs[0])
    }

    func testRemoveFailureIsLogged() {
        let store = makeStore()
        store.save([0x5750: 1])
        fileSystem.failRemoves = true
        store.save([:])
        XCTAssertEqual(logs.count, 1)
    }

    func testCorruptFileIsLoggedAndReadsAsEmpty() {
        fileSystem.files[fileURL] = Data("not json".utf8)
        XCTAssertEqual(makeStore().load(), [:])
        XCTAssertEqual(logs.count, 1)
    }

    func testMissingFileIsNotAnError() {
        XCTAssertEqual(makeStore().load(), [:])
        XCTAssertTrue(logs.isEmpty)
    }
}

@MainActor
final class GunPlayerClassifierTests: XCTestCase {
    /// HID keyboard usages: Q is distinctive for player 1, U for player 2,
    /// Y is sent by both layouts.
    private let keyQ: UInt32 = 0x14
    private let keyU: UInt32 = 0x18
    private let keyY: UInt32 = 0x1C

    private func makeClassifier(_ fileSystem: RecordingFileSystem) -> GunPlayerClassifier {
        GunPlayerClassifier(store: GunPlayerStore(directory: URL(fileURLWithPath: "/support"),
                                                  fileSystem: fileSystem, log: { _ in }))
    }

    /// Regression: every distinctive key press rewrote the JSON file even
    /// when the gun's player had not changed.
    func testRepeatedKeyPressesSaveOnlyOnce() {
        let fileSystem = RecordingFileSystem()
        let classifier = makeClassifier(fileSystem)

        XCTAssertEqual(classifier.classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun"), 1)
        XCTAssertEqual(classifier.classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun"), 1)
        XCTAssertEqual(classifier.classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun"), 1)

        XCTAssertEqual(fileSystem.writeCount, 1)
        XCTAssertEqual(classifier.player(forPID: 0x5750), 1)
    }

    func testPlayerChangeIsSavedAgain() {
        let fileSystem = RecordingFileSystem()
        let classifier = makeClassifier(fileSystem)

        classifier.classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun")
        XCTAssertEqual(classifier.classify(keyboardUsage: keyU, pid: 0x5750, name: "gun"), 2)

        XCTAssertEqual(fileSystem.writeCount, 2)
        XCTAssertEqual(makeClassifier(fileSystem).player(forPID: 0x5750), 2)
    }

    func testSharedKeyClassifiesNothingAndSavesNothing() {
        let fileSystem = RecordingFileSystem()
        let classifier = makeClassifier(fileSystem)

        XCTAssertNil(classifier.classify(keyboardUsage: keyY, pid: 0x5750, name: "gun"))
        XCTAssertEqual(fileSystem.writeCount, 0)
        XCTAssertNil(classifier.player(forPID: 0x5750))
    }

    func testRestoredAssignmentIsNotRewritten() {
        let fileSystem = RecordingFileSystem()
        makeClassifier(fileSystem).classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun")
        let restored = makeClassifier(fileSystem)

        restored.classify(keyboardUsage: keyQ, pid: 0x5750, name: "gun")
        XCTAssertEqual(fileSystem.writeCount, 1)
    }
}
