import XCTest
@testable import mamer

@MainActor
final class CabinetPanelSceneViewTests: XCTestCase {
    /// Renders the scene off-screen and verifies the buttons actually draw:
    /// a transparent result means the geometry never reached the camera.
    func testSnapshotContainsOpaquePixels() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120))
        view.layoutSubtreeIfNeeded()
        let snapshot = view.snapshot()

        guard let tiff = snapshot.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
            XCTFail("snapshot has no bitmap")
            return
        }

        var hasOpaque = false
        let stride = 8
        var y = 0
        while y < rep.pixelsHigh && !hasOpaque {
            var x = 0
            while x < rep.pixelsWide && !hasOpaque {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.1 {
                    hasOpaque = true
                }
                x += stride
            }
            y += stride
        }
        XCTAssertTrue(hasOpaque, "panel scene rendered no visible pixels")
    }

    /// Each hit rect must overlap the rendered buttons: scan the rect for
    /// any opaque pixel.
    func testProjectedRectsCoverRenderedButtons() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120))
        view.layoutSubtreeIfNeeded()
        let snapshot = view.snapshot()

        guard let tiff = snapshot.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
            XCTFail("snapshot has no bitmap")
            return
        }

        let rects = view.projectedRects(in: view.bounds)
        // d-pad (4) + scroll arrows (2) + select (1) + swap chevrons (2).
        XCTAssertEqual(rects.count, 9)

        for (control, rect) in rects {
            var hit = false
            let minX = Int((rect.minX / view.bounds.width) * CGFloat(rep.pixelsWide))
            let maxX = Int((rect.maxX / view.bounds.width) * CGFloat(rep.pixelsWide))
            let minY = Int((rect.minY / view.bounds.height) * CGFloat(rep.pixelsHigh))
            let maxY = Int((rect.maxY / view.bounds.height) * CGFloat(rep.pixelsHigh))
            var y = minY
            while y <= maxY && !hit {
                var x = minX
                while x <= maxX && !hit {
                    if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.1 {
                        hit = true
                    }
                    x += 3
                }
                y += 3
            }
            XCTAssertTrue(hit, "\(control) rect contains no rendered pixels")
        }
    }

    /// Padded rects overlap between d-pad arms; the nearest center must win
    /// so a click near a button resolves to that button.
    func testNearestCenterWinsOnOverlap() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120))
        view.layoutSubtreeIfNeeded()
        let rects = view.projectedRects(in: view.bounds)

        let up = rects[.dPad(dx: 0, dy: 1)]!
        let down = rects[.dPad(dx: 0, dy: -1)]!

        // Probe just inside each rect, offset toward the other arm.
        XCTAssertEqual(view.control(at: NSPoint(x: up.midX, y: up.midY - 8), in: view.bounds), .dPad(dx: 0, dy: 1))
        XCTAssertEqual(view.control(at: NSPoint(x: down.midX, y: down.midY + 8), in: view.bounds), .dPad(dx: 0, dy: -1))
    }

    /// The control-selector panel exposes one non-empty hit rect per
    /// docked controller, ordered left to right without overlap.
    func testControlSelectorExposesThreeChoices() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120))
        view.setKind(.controlSelector)
        view.layoutSubtreeIfNeeded()

        let rects = ControlChoice.allCases.map { view.selectorRect(for: $0, in: view.bounds) }
        XCTAssertEqual(rects.count, 3)
        for rect in rects {
            XCTAssertFalse(rect.isEmpty, "every choice has a hit rect")
            XCTAssertTrue(view.bounds.intersects(rect), "hit rects stay on the panel")
        }
        XCTAssertEqual(rects.map(\.midX), rects.map(\.midX).sorted(), "slots ordered left to right")
        for pair in zip(rects, rects.dropFirst()) {
            XCTAssertTrue(pair.0.maxX <= pair.1.minX, "slots do not overlap")
        }

        // Selecting a choice records it and lifts the prop; nil clears it.
        view.setSelected(.fightStick)
        XCTAssertEqual(view.selectedChoice, .fightStick)
        view.setSelected(nil)
        XCTAssertNil(view.selectedChoice)
    }
}
