import Clocks
import AppKit
import XCTest
@testable import OmniEmu

/// Drags on the cover of a page, as the mouse does it.
@MainActor
final class CoverDragTests: XCTestCase {
    private final class PlainScans: BoxScanFinding {
        func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans? { BoxScans(back: plain(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), width: 70), spine: plain(NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), width: 8)) }

        private func plain(_ color: NSColor, width: CGFloat) -> Data? {
            let image = NSImage(size: NSSize(width: width, height: 100), flipped: false) { rect in
                color.setFill()
                rect.fill()
                return true
            }
            return image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        }
    }

    private func wait(_ seconds: Double) { RunLoop.main.run(until: Date() + seconds) }

    private func event(_ type: NSEvent.EventType, _ point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// As AppKit does it: the view under the pointer gets the whole drag.
    /// Windows dispatch no events by themselves in a test.
    private func drag(from start: NSPoint, by distances: [CGFloat], in window: NSWindow, then check: () throws -> Void = {}) throws {
        let hit = try XCTUnwrap(window.contentView?.hitTest(start))
        hit.mouseDown(with: try event(.leftMouseDown, start, in: window))
        for distance in distances {
            hit.mouseDragged(with: try event(.leftMouseDragged, NSPoint(x: start.x + distance, y: start.y), in: window))
            wait(0.03)
        }
        try check()
        hit.mouseUp(with: try event(.leftMouseUp, NSPoint(x: start.x + (distances.last ?? 0), y: start.y), in: window))
    }

    /// `point` is measured from the top.
    private func color(at point: CGPoint, in view: NSView) throws -> NSColor {
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        return try XCTUnwrap(bitmap.colorAt(x: Int(point.x * scale), y: Int(point.y * scale))?.usingColorSpace(.sRGB))
    }

    /// Plastic lies over the picture, so it is never pure.
    private func isRed(at point: CGPoint, in view: NSView) throws -> Bool {
        let color = try color(at: point, in: view)
        return color.redComponent > 2 * max(color.greenComponent, color.blueComponent)
    }

    func testADragOnThePageTurnsTheBoxToItsBack() throws {
        let game = GameDefinition.fixture(shortName: "jak", title: "Jak X", emulatorID: "pcsx2", consoleKey: "ps2", consoleTitle: "PS2")
        let history = PlayHistoryStore(paths: .fixture, fs: FakeFS(), clock: DateClockImpl())
        let model = HomeModel.fixture(boxScans: PlainScans())
        let home = HomeViewController(model: model, history: history)
        defer { home.tearDown() }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = home.view
        window.layoutIfNeeded()
        model.show([game], withShelves: false)
        model.open(game, tileID: "a", source: CGRect(x: 0, y: 0, width: 70, height: 100), cover: nil)
        wait(0.6)
        XCTAssertEqual(model.page?.stage, .shown)

        let packaging = model.packaging(for: game, cover: nil)
        let cover = GamePageLayout(size: home.view.bounds.size)
            .coverRect(aspect: packaging.aspect(aroundCover: GamePageLayout.aspect(of: nil)))
        // Off the middle, where the title is.
        let seen = CGPoint(x: cover.midX, y: cover.minY + cover.height * 0.25)
        XCTAssertFalse(try isRed(at: seen, in: home.view))
        // The capture leaves out the perspective: the spine is drawn flat,
        // over the left of the front.
        let left = try color(at: CGPoint(x: cover.minX + cover.height * 0.05, y: cover.midY), in: home.view)
        XCTAssertGreaterThan(left.greenComponent, 1.5 * max(left.redComponent, left.blueComponent), "at rest it shows its spine")

        let start = NSPoint(x: cover.midX - 100, y: home.view.bounds.height - cover.midY)
        // Half a turn, at 0.45 degrees a point.
        try drag(from: start, by: (1 ... 10).map { CGFloat($0) * 40 }, in: window) {
            XCTAssertTrue(try isRed(at: seen, in: home.view), "the back is in view")
        }
        wait(0.8)
        XCTAssertEqual(model.page?.stage, .shown, "a drag is not a click")

        try drag(from: start, by: [2], in: window)
        XCTAssertEqual(model.page?.stage, .zoomed, "a click still enlarges")
    }
}
