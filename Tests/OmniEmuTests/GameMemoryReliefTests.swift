import Clocks
import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class GameMemoryReliefTests: XCTestCase {
    private final class Screen: PictureScreen {
        var isOnScreen: Bool
        private(set) var log: [String] = []
        init(isOnScreen: Bool) { self.isOnScreen = isOnScreen }
        func dropPictures() { log.append("drop") }
        func restorePictures() { log.append("restore") }
    }

    private actor Cache: MemoryCache {
        private(set) var timesEmptied = 0
        func emptyMemory() { timesEmptied += 1 }
    }

    /// Sleeps until told that the time is up.
    private actor Alarm {
        private(set) var requested: [Duration] = []
        private var sleepers: [CheckedContinuation<Void, Never>] = []
        func sleep(_ duration: Duration) async {
            requested.append(duration)
            await withCheckedContinuation { sleepers.append($0) }
        }
        func ring() {
            sleepers.forEach { $0.resume() }
            sleepers = []
        }
    }

    private let hidden = Screen(isOnScreen: false)
    private let visible = Screen(isOnScreen: true)
    private let cache = Cache()
    private let alarm = Alarm()
    private let notifications = NotificationCenter()

    private func makeRelief() -> GameMemoryReliefImpl {
        GameMemoryReliefImpl(
            screens: [hidden, visible], caches: [cache], sleep: { [alarm] in await alarm.sleep($0) }, notifications: notifications
        )
    }

    private func wait(for condition: () async -> Bool) async throws {
        for _ in 0 ..< 200 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("never happened")
    }

    private func sightChanges() {
        notifications.post(name: NSWindow.didChangeOcclusionStateNotification, object: nil)
    }

    func testAfterThirtySecondsWhatNobodySeesGoesUntilTheGameEnds() async throws {
        let relief = makeRelief()
        relief.gameDidStart()
        try await wait { await alarm.requested == [.seconds(30)] }
        XCTAssertEqual(hidden.log, [])

        await alarm.ring()
        try await wait { await cache.timesEmptied == 1 }
        XCTAssertEqual(hidden.log, ["drop"])
        XCTAssertEqual(visible.log, [], "the user may be looking at it")

        relief.gameEnded()
        XCTAssertEqual(hidden.log, ["drop", "restore"])
        XCTAssertEqual(visible.log, [])
    }

    func testAShortGameDropsNothing() async throws {
        let relief = makeRelief()
        relief.gameDidStart()
        try await wait { await !alarm.requested.isEmpty }
        relief.gameEnded()
        await alarm.ring()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(hidden.log, [])
        let timesEmptied = await cache.timesEmptied
        XCTAssertEqual(timesEmptied, 0)
    }

    func testAScreenHasItsPicturesWhileItCanBeSeen() async throws {
        let relief = makeRelief()
        relief.gameDidStart()
        try await wait { await !alarm.requested.isEmpty }
        await alarm.ring()
        try await wait { await cache.timesEmptied == 1 }

        hidden.isOnScreen = true
        sightChanges()
        XCTAssertEqual(hidden.log, ["drop", "restore"])
        hidden.isOnScreen = false
        sightChanges()
        XCTAssertEqual(hidden.log, ["drop", "restore", "drop"])
        try await wait { await cache.timesEmptied == 2 }

        relief.gameEnded()
        sightChanges()
        XCTAssertEqual(hidden.log, ["drop", "restore", "drop", "restore"], "no game, nothing to make room for")
    }

    // MARK: - The caches

    func testAnIndexIsReadFromDiskAgainWithoutBuildingIt() async {
        let fs = FakeFS()
        let builds = Cache()
        let index = DownloadedIndex<[String: String]>(
            label: "test", cacheFile: URL(fileURLWithPath: "/fake/cache/test.json"), maxAge: 3600, fs: fs, clock: DateClockImpl(),
            build: { await builds.emptyMemory(); return ["a": "b"] }
        )
        _ = await index.index()
        await index.emptyMemory()
        let again = await index.index()
        XCTAssertEqual(again, ["a": "b"])
        let count = await builds.timesEmptied
        XCTAssertEqual(count, 1)
    }

    // MARK: - The shelves

    private final class Stills: BoxStills {
        private(set) var served = 0
        private final class Reference { weak var image: CGImage? }
        private var references: [Reference] = []
        var alive: Int { references.filter { $0.image != nil }.count }

        func still(for request: BoxStillRequest) async -> BoxStill? {
            guard let context = CGContext(
                data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let image = context.makeImage() else { return nil }
            served += 1
            let reference = Reference()
            reference.image = image
            references.append(reference)
            return BoxStill(image: image, scale: 1, boxHeight: request.size.height)
        }
    }

    func testTheShelvesLetGoOfTheirPicturesInAWindowNobodySees() async throws {
        let stills = Stills()
        let fs = FakeFS()
        let history = PlayHistoryStore(paths: .fixture, fs: fs, clock: StubDateClock { Date(timeIntervalSince1970: 0) })
        let model = HomeModel.fixture(fs: fs, history: history, boxStills: stills)
        let home = HomeViewController(model: model, history: history)
        defer { home.tearDown() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = home.view
        defer { window.close() }
        model.show((0 ..< 3).map {
            GameDefinition.fixture(shortName: "g\($0)", emulatorID: "pcsx2", consoleKey: "ps2", consoleTitle: "PlayStation 2")
        })
        window.orderFront(nil)
        window.layoutIfNeeded()
        try await wait { stills.served == 3 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(stills.alive, 3)

        window.orderOut(nil)
        home.dropPictures()
        try await wait { stills.alive == 0 }
        model.reloadArtwork()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(stills.served, 3, "artwork that arrives meanwhile waits")

        window.orderFront(nil)
        home.restorePictures()
        window.layoutIfNeeded()
        try await wait { stills.alive == 3 }
    }
}
