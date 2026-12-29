import XCTest
@testable import OmniEmu

@MainActor
final class CabinetBezelViewTests: XCTestCase {
    private func makeBezel(width: CGFloat = 1600, height: CGFloat = 900) -> CabinetBezelView {
        let bezel = CabinetBezelView(frame: NSRect(x: 0, y: 0, width: width, height: height), propModels: SelectorPropModels(resources: .omniEmu))
        bezel.needsLayout = true
        bezel.layoutSubtreeIfNeeded()
        return bezel
    }

    func testDPadHitRegionsMapToGamepadConventions() {
        let bezel = makeBezel()
        // The scene occupies the panel inset rect, so hit fractions are
        // relative to that rect.
        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        let center = NSPoint(x: controls.minX + controls.width * 0.28, y: controls.midY)

        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x, y: center.y + 20)), .dPad(dx: 0, dy: 1))
        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x, y: center.y - 20)), .dPad(dx: 0, dy: -1))
        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x - 20, y: center.y)), .dPad(dx: -1, dy: 0))
        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x + 20, y: center.y)), .dPad(dx: 1, dy: 0))
    }

    func testScrollArrowsMapUpAndDown() {
        let bezel = makeBezel()
        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        let center = NSPoint(x: controls.minX + controls.width * 0.72, y: controls.midY)

        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x, y: center.y + 18)), .scroll(direction: -1))
        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x, y: center.y - 18)), .scroll(direction: 1))
    }

    func testSelectButtonHitRegion() {
        let bezel = makeBezel()
        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        let center = NSPoint(x: controls.minX + controls.width * 0.40, y: controls.midY)

        XCTAssertEqual(bezel.panelControl(at: center), .select)
        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: center.x + 10, y: center.y + 10)), .select)
    }

    func testMissOutsideControlsReturnsNil() {
        let bezel = makeBezel()
        let panel = bezel.cabinetRects.panel

        // Bare deck between the coin slot and the scroll arrows.
        XCTAssertNil(bezel.panelControl(at: NSPoint(x: panel.minX + panel.width * 0.61, y: panel.midY)))
        XCTAssertNil(bezel.panelControl(at: NSPoint(x: 10, y: 10)))
    }

    func testCoinSlotHitRegionIsTheMiddleOfTheDeck() {
        let bezel = makeBezel()
        let panel = bezel.cabinetRects.panel

        XCTAssertEqual(bezel.panelControl(at: NSPoint(x: panel.midX, y: panel.midY)), .insertCoin)
    }

    /// Headless windows never dispatch mouse events, so the tests verify the
    /// two pieces AppKit wires together in a live window: the hit-test chain
    /// returns the panel scene for control points, and the scene's
    /// mouseDown fires the callback.
    private func makeHostedBezel() -> (bezel: CabinetBezelView, scene: NSView) {
        let bezel = makeBezel()
        let window = NSWindow(contentRect: bezel.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = bezel
        bezel.needsLayout = true
        bezel.layoutSubtreeIfNeeded()
        guard let scene = bezel.subviews.first else {
            fatalError("bezel has no panel scene subview")
        }
        return (bezel, scene)
    }

    private func mouseDownEvent(at point: NSPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: point,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        )!
    }

    func testMouseDownOnDPadRoutesToCallback() {
        let (bezel, scene) = makeHostedBezel()
        let window = bezel.window!

        var fired: CabinetBezelView.PanelControl?
        bezel.onPanelControl = { control, _ in fired = control }

        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        let downArm = NSPoint(x: controls.minX + controls.width * 0.28, y: controls.midY - 20)

        // Hit-test chain: the point resolves to the panel scene.
        XCTAssertTrue(bezel.hitTest(downArm) === scene)

        scene.mouseDown(with: mouseDownEvent(at: downArm, window: window))
        XCTAssertEqual(fired, .dPad(dx: 0, dy: -1))
    }

    func testMouseDownOnScrollArrowRoutesToCallback() {
        let (bezel, scene) = makeHostedBezel()
        let window = bezel.window!

        var fired: CabinetBezelView.PanelControl?
        bezel.onPanelControl = { control, _ in fired = control }

        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        let downArrow = NSPoint(x: controls.minX + controls.width * 0.72, y: controls.midY - 18)

        XCTAssertTrue(bezel.hitTest(downArrow) === scene)

        scene.mouseDown(with: mouseDownEvent(at: downArrow, window: window))
        XCTAssertEqual(fired, .scroll(direction: 1))
    }

    func testClickOutsideControlsFallsThroughToBezel() {
        let (bezel, _) = makeHostedBezel()

        let controls = bezel.cabinetRects.panel.insetBy(dx: 10, dy: 8)
        // Bare deck between the coin slot and the scroll arrows.
        let empty = NSPoint(x: controls.minX + controls.width * 0.61, y: controls.midY)
        XCTAssertTrue(bezel.hitTest(empty) === bezel)
    }
}
