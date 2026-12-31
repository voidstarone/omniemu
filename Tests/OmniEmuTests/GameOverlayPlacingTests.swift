import Clocks
import AppKit
import PlayerControl
import XCTest
@testable import OmniEmu

/// Stays off the screen, wherever it is put.
@MainActor
private final class HostWindow: NSWindow, GameOverlayHostWindow {
    var isUnderOverlay = false

    init() {
        super.init(
            contentRect: NSRect(x: -9000, y: -9000, width: 600, height: 450), styleMask: .borderless, backing: .buffered, defer: true
        )
        isReleasedWhenClosed = false
    }

    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// A picture for every state but the quick one.
@MainActor
private final class FakePictures: StatePictureLoading {
    func picture(of save: GameSave) async -> CGImage? {
        guard save != .quick, let context = CGContext(
            data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return context.makeImage()
    }
}

@MainActor
private final class FakePlacing: GameOverlayPlacing {
    var onOverlayPlaceChange: (() -> Void)?
    var place: GameOverlayPlace? {
        didSet { onOverlayPlaceChange?() }
    }
    func overlayPlace(forGame pid: Int32) -> GameOverlayPlace? { pid == 7 ? place : nil }
}

@MainActor
final class GameOverlayPlacingTests: XCTestCase {
    private let screen = NSRect(x: -9000, y: -9000, width: 90, height: 60)

    private func isScreen(_ place: GameOverlayPlace?) -> Bool {
        if case .screen(screen) = place { true } else { false }
    }

    func testGamesWithoutAWindowOfTheirOwnGetTheWholeScreen() {
        let windows = FakePlacing(), host = HostWindow()
        let placing = GameOverlayPlacingImpl(windows: windows, screenFrame: { _ in self.screen })
        XCTAssertTrue(isScreen(placing.overlayPlace(forGame: 7)))
        var changes = 0
        placing.onOverlayPlaceChange = { changes += 1 }
        windows.place = .window(host)
        XCTAssertEqual(changes, 1)
        guard case .window(let window) = placing.overlayPlace(forGame: 7) else { return XCTFail("not over the window") }
        XCTAssertTrue(window === host)
        XCTAssertTrue(isScreen(placing.overlayPlace(forGame: 8)), "an emulator beside it")
    }
}

@MainActor
final class GameOverlayPanelTests: XCTestCase {
    private let placing = FakePlacing()
    private let host = HostWindow()
    private lazy var controller: GameOverlayPanelController = {
        let resolver = ArtworkResolver(artworkDirectories: [:], paths: .fixture, fs: FakeFS())
        return GameOverlayPanelController(artworkLoader: ArtworkImageLoader(resolver: resolver), placing: placing, pictures: FakePictures(), clock: DateClockImpl())
    }()
    private var panel: NSWindow? { host.childWindows?.first }

    private func show() {
        controller.show(
            GameOverlaySession(game: .fixture(), emulatorName: "X", pid: 7, startedAt: Date()),
            menu: GameOverlayMenu(hasEmulatorMenu: false, canSave: true)
        )
    }

    override func tearDown() async throws {
        controller.hide()
        host.close()
    }

    func testTheOverlayGoesWithTheWindow() {
        placing.place = .window(host)
        show()
        XCTAssertEqual(panel?.frame, host.frame)
        XCTAssertEqual(panel?.level, host.level)
        XCTAssertTrue(host.isUnderOverlay)
        host.setFrame(NSRect(x: -8000, y: -8500, width: 900, height: 700), display: false)
        placing.onOverlayPlaceChange?()
        XCTAssertEqual(panel?.frame, host.frame)
        controller.hide()
        XCTAssertNil(panel)
        XCTAssertFalse(host.isUnderOverlay)
        placing.onOverlayPlaceChange?()
        XCTAssertNil(panel, "closed for good")
    }

    func testAWindowUnderTheOverlayLeavesItTheKeyboard() {
        let window = PlayerWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        var changes: [Bool] = []
        window.onOverlay = { changes.append($0) }
        XCTAssertTrue(window.canBecomeKey)
        window.isUnderOverlay = true
        XCTAssertFalse(window.canBecomeKey)
        window.isUnderOverlay = false
        XCTAssertTrue(window.canBecomeKey)
        XCTAssertEqual(changes, [true, false])
    }

    func testFullScreenTakesTheOverlayOffTheWindowAndBack() throws {
        placing.place = .window(host)
        show()
        let panel = try XCTUnwrap(panel)
        let screen = NSRect(x: -9000, y: -9000, width: 1600, height: 900)
        placing.place = .screen(screen)
        XCTAssertNil(self.panel)
        XCTAssertFalse(host.isUnderOverlay)
        XCTAssertEqual(panel.frame, screen)
        XCTAssertGreaterThan(panel.level, .screenSaver)
        placing.place = .window(host)
        XCTAssertTrue(self.panel === panel)
        XCTAssertEqual(panel.frame, host.frame)
        XCTAssertEqual(panel.level, .normal)
    }
}

@MainActor
final class GameOverlayViewTests: XCTestCase {
    private func makeView(_ size: NSSize, title: String, hasArtwork: Bool) -> GameOverlayView {
        var menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: true, actions: [.saveState, .reset], saves: [.quick])
        menu.select(.quit)
        let game = GameDefinition.fixture(title: title)
        let view = GameOverlayView(
            session: GameOverlaySession(game: game, emulatorName: "OmniEmu", pid: 7, startedAt: Date(timeIntervalSinceNow: -4000)),
            items: menu.items, pictures: FakePictures()
        )
        view.appearance = NSAppearance(named: .darkAqua)
        view.update(menu)
        view.updateTimes(now: Date())
        view.setFrameSize(size)
        if hasArtwork {
            view.artwork = NSImage(size: NSSize(width: 300, height: 400), flipped: false) {
                NSColor.systemTeal.setFill()
                $0.fill()
                return true
            }
        }
        view.layoutSubtreeIfNeeded()
        return view
    }

    /// The parts that are seen, in the view's coordinates.
    private func parts(of view: GameOverlayView) -> [NSRect] {
        func leaves(_ parent: NSView) -> [NSView] {
            parent.subviews.filter { !$0.isHidden }.flatMap { $0 is NSStackView ? leaves($0) : [$0] }
        }
        return leaves(view).map { $0.convert($0.bounds, to: view) }
    }

    /// Every state can be reached, whatever the size of the window.
    func testTheSelectedStateIsInViewWithItsPicture() async throws {
        let saves = (0 ..< 12).map {
            GameSave.kept(SavedState(file: URL(fileURLWithPath: "/s/\($0).state"), date: Date(timeIntervalSinceReferenceDate: Double($0) * 90_000)))
        } + [.quick]
        for size in [NSSize(width: 600, height: 450), NSSize(width: 1000, height: 450), NSSize(width: 1920, height: 1080)] {
            let view = makeView(size, title: "Pong", hasArtwork: true)
            var menu = GameOverlayMenu(hasEmulatorMenu: false, canSave: true, saves: saves)
            menu.select(.states)
            _ = menu.handle(.activate)
            let states = try XCTUnwrap(view.subviews.compactMap { $0 as? GameOverlayStatesView }.first)
            for item in menu.items {
                view.update(menu)
                view.layoutSubtreeIfNeeded()
                XCTAssertEqual(menu.selection, item)
                let rows = states.subviews.compactMap { $0 as? GameOverlayStateRow }.filter { !$0.isHidden }
                XCTAssertTrue(rows.contains { $0.isHighlightedItem && $0.item == item }, "\(size) \(item)")
                XCTAssertTrue(rows.allSatisfy { states.bounds.contains($0.frame) }, "\(size)")
                for (index, row) in rows.enumerated() {
                    XCTAssertFalse(rows[(index + 1)...].contains { $0.frame.intersects(row.frame) })
                }
                _ = menu.handle(.down)
            }
            // Back at the first.
            view.update(menu)
            let preview = try XCTUnwrap(states.subviews.compactMap { $0 as? NSImageView }.first)
            for _ in 0 ..< 200 where preview.image == nil { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertNotNil(preview.image)
            XCTAssertGreaterThan(preview.frame.width, 200)
            XCTAssertTrue(states.bounds.contains(preview.frame))
        }
    }

    func testNothingIsCutOffOrOverlapsInAnyWindow() {
        let titles = ["Pong", "The Legend of the Extraordinarily Long Title: Return of the Subtitle, Special Anniversary Edition (Disc 1)"]
        let sizes = [(600, 450), (600, 1000), (960, 720), (1000, 450), (1512, 945), (1920, 1080)].map { NSSize(width: $0.0, height: $0.1) }
        for title in titles {
            for size in sizes {
                for hasArtwork in [false, true] {
                    let view = makeView(size, title: title, hasArtwork: hasArtwork), parts = parts(of: view)
                    XCTAssertGreaterThanOrEqual(parts.count, 12)
                    for (index, part) in parts.enumerated() {
                        XCTAssertTrue(view.bounds.contains(part), "\(size) \(title): \(part)")
                        for other in parts[(index + 1)...] {
                            XCTAssertFalse(part.insetBy(dx: 1, dy: 1).intersects(other), "\(size) \(title): \(part) \(other)")
                        }
                    }
                }
            }
        }
    }
}
