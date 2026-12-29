import XCTest
@testable import OmniEmu

@MainActor
final class PanelLayoutTests: XCTestCase {
    private let rect = CGRect(x: 0, y: 0, width: 1200, height: 120)

    func testGroupOffsetsComeFromTheGeometryFractions() {
        let width: CGFloat = 1000
        XCTAssertEqual(PanelLayout.groupOffsetX(for: .dPad(dx: 0, dy: 1), width: width), -220, accuracy: 0.001)
        XCTAssertEqual(PanelLayout.groupOffsetX(for: .scroll(direction: 1), width: width), 220, accuracy: 0.001)
        XCTAssertEqual(PanelLayout.groupOffsetX(for: .select, width: width), -100, accuracy: 0.001)
        XCTAssertEqual(PanelLayout.groupOffsetX(for: .swapPanel(direction: -1), width: width), 320, accuracy: 0.001)
        XCTAssertEqual(PanelLayout.groupOffsetX(for: .swapPanel(direction: 1), width: width), 400, accuracy: 0.001)
    }

    func testControlsPerPanelKind() {
        XCTAssertEqual(PanelLayout.controls(for: .controls).count, 10)
        XCTAssertEqual(PanelLayout.controls(for: .controlSelector).count, 2)
    }

    func testProjectedRectsAreKeyedByMountedControls() {
        XCTAssertEqual(Set(PanelLayout.projectedRects(for: .controls, in: rect).keys), Set(PanelLayout.controls(for: .controls)))
        XCTAssertEqual(Set(PanelLayout.projectedRects(for: .controlSelector, in: rect).keys), Set(PanelLayout.controls(for: .controlSelector)))
    }

    func testControlAtCenterOfEachRectResolvesToThatControl() {
        for (control, controlRect) in PanelLayout.projectedRects(for: .controls, in: rect) {
            let hit = PanelLayout.control(at: CGPoint(x: controlRect.midX, y: controlRect.midY), for: .controls, in: rect)
            XCTAssertEqual(hit, control)
        }
    }

    func testEqualWeightSlotsAreOrderedAndEvenlySpaced() {
        let scale = PanelLayout.scale(forHeight: rect.height)
        for count in 1...6 {
            let xs = PanelLayout.choiceCenterXs(weights: Array(repeating: 1, count: count), width: rect.width, scale: scale)
            XCTAssertEqual(xs, xs.sorted())
            let gaps = zip(xs, xs.dropFirst()).map { $1 - $0 }
            for gap in gaps {
                XCTAssertEqual(gap, gaps[0], accuracy: 0.001)
            }
        }
    }

    /// A heavier slot pushes its neighbours further away.
    func testHeavierSlotsTakeMoreOfTheSpan() {
        let scale = PanelLayout.scale(forHeight: rect.height)
        let even = PanelLayout.choiceCenterXs(weights: [1, 1, 1], width: rect.width, scale: scale)
        let heavy = PanelLayout.choiceCenterXs(weights: [2, 1, 1], width: rect.width, scale: scale)
        XCTAssertGreaterThan(heavy[1] - heavy[0], even[1] - even[0])
    }

    /// Slots never reach the swap chevrons on the right end of the deck.
    func testSelectorRectsStayClearOfTheSwapChevrons() {
        let choices = ControlChoiceCatalog.standard.choices
        let chevron = PanelLayout.projectedRects(for: .controlSelector, in: rect)[.swapPanel(direction: -1)]!
        for (choice, choiceRect) in PanelLayout.selectorRects(for: choices, in: rect) {
            XCTAssertLessThanOrEqual(choiceRect.maxX, chevron.minX, "\(choice.id) overlaps the chevrons")
        }
    }

    /// The rendered nodes and the analytic hit rects must agree: project
    /// each node's scene position through the same camera and it has to
    /// land inside that control's hit rect.
    func testSceneNodesProjectInsideTheirHitRects() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120), propModels: SelectorPropModels(resources: .omniEmu))
        view.layoutSubtreeIfNeeded()
        view.updateProjection()
        let projection = PanelProjection(rect: view.bounds)

        let rects = view.projectedRects(in: view.bounds)
        XCTAssertFalse(rects.isEmpty)
        for (control, controlRect) in rects {
            guard let world = view.worldPosition(of: control),
                  let screen = projection.point(forWorld: world) else {
                XCTFail("\(control) has no scene node")
                continue
            }
            XCTAssertTrue(controlRect.contains(screen), "\(control) renders at \(screen), outside hit rect \(controlRect)")
        }
    }

    func testSelectorPropsProjectInsideTheirHitRects() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 1200, height: 120), propModels: SelectorPropModels(resources: .omniEmu))
        let choices = ControlChoiceCatalog.standard.choices
        view.setChoices(choices)
        view.setKind(.controlSelector)
        view.layoutSubtreeIfNeeded()
        view.updateProjection()
        let projection = PanelProjection(rect: view.bounds)

        for choice in choices {
            // The gun model is loaded from the app bundle; absent in some
            // test hosts.
            guard let world = view.worldPosition(of: choice),
                  let screen = projection.point(forWorld: world) else { continue }
            XCTAssertTrue(view.selectorRect(for: choice, in: view.bounds)?.contains(screen) == true, "\(choice.id) renders outside its hit rect")
        }
    }

    func testHitRectsDoNotDependOnTheViewFrame() {
        let view = CabinetPanelSceneView(frame: NSRect(x: 0, y: 0, width: 300, height: 50), propModels: SelectorPropModels(resources: .omniEmu))
        XCTAssertEqual(view.projectedRects(in: rect), PanelLayout.projectedRects(for: .controls, in: rect))
    }
}
