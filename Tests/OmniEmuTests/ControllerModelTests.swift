import GunCalibrationLib
import XCTest
@testable import OmniEmu

@MainActor
final class ControllerModelTests: XCTestCase {
    private static let allDescriptors =
        PadFamily.allCases.map(\.model) + [.rs3Reaper] + ConsoleControllerCatalog.entries.map(\.model)
        + ConsoleGunCatalog.guns.map(\.model)

    /// A console added to the catalog needs a controller too.
    func testEveryConsoleHasAController() {
        for console in ConsoleCatalog.all {
            XCTAssertNotNil(ConsoleControllerCatalog.controller(forConsoleKey: console.key), console.title)
        }
        let keys = ConsoleControllerCatalog.entries.flatMap(\.consoleKeys)
        XCTAssertEqual(keys.count, Set(keys).count, "a console is listed twice")
    }

    /// Selecting a control must turn the model so that it can be clicked,
    /// which also proves nothing covers it.
    func testSelectingAControlBringsItWithinReach() {
        for descriptor in Self.allDescriptors {
            let view = ControllerModelView(descriptor: descriptor, bundle: .omniEmu)
            view.animatesTurns = false
            view.translatesAutoresizingMaskIntoConstraints = true
            view.frame = NSRect(x: 0, y: 0, width: 540, height: 360)
            var reachable: [ControllerViewAngle: Set<String>] = [:]
            // Motions belong to no part that could be clicked.
            for control in descriptor.controls where !control.isMotion {
                let angle = control.viewAngle ?? descriptor.restAngle
                view.selectedControlID = control.id
                if reachable[angle] == nil {
                    reachable[angle] = controlsWithinReach(in: view)
                }
                XCTAssertTrue(
                    reachable[angle]?.contains(control.id) == true,
                    "\(descriptor.displayName): \(control.label)"
                )
            }
        }
    }

    /// Ids found by clicking a grid of points all over the view.
    private func controlsWithinReach(in view: ControllerModelView) -> Set<String> {
        _ = view.snapshot()
        var found: Set<String> = []
        for x in stride(from: 0, to: view.bounds.width, by: 5) {
            for y in stride(from: 0, to: view.bounds.height, by: 5) {
                view.controlID(at: NSPoint(x: x, y: y)).map { _ = found.insert($0) }
            }
        }
        return found
    }

    /// Node names are the contract between the Blender scripts and the app.
    func testEveryDescribedControlExistsInItsModel() {
        for descriptor in Self.allDescriptors {
            let view = ControllerModelView(descriptor: descriptor, bundle: .omniEmu)
            XCTAssertTrue(view.hasModel, descriptor.resourceName)
            XCTAssertEqual(view.resolvedControlIDs, Set(descriptor.controls.map(\.id)), descriptor.resourceName)
        }
    }

    func testDescriptorsCoverTheirControlSets() {
        for family in PadFamily.allCases {
            XCTAssertEqual(
                Set(family.model.controls.flatMap(\.inputs).map(\.id)),
                Set(PadControl.allCases.filter { !family.missing.contains($0) }.map(\.rawValue)),
                family.rawValue
            )
        }
        let profile = Set(RS3ReaperProfile.controls.map(\.id))
        XCTAssertTrue(Set(ControllerModelDescriptor.rs3Reaper.controls.map(\.id)).isSubset(of: profile))
        let buttons = RS3ReaperProfile.controls.filter { $0.kind == .button }.map(\.id)
        XCTAssertTrue(Set(buttons).isSubset(of: Set(ControllerModelDescriptor.rs3Reaper.controls.map(\.id))))
    }

    /// Clicking what is drawn must find controls: scan the front view.
    func testFrontViewClicksReachTheFaceButtons() {
        let view = ControllerModelView(descriptor: .xboxPad, bundle: .omniEmu)
        view.translatesAutoresizingMaskIntoConstraints = true
        view.frame = NSRect(x: 0, y: 0, width: 540, height: 360)
        let found = controlsWithinReach(in: view)
        let onFace: [PadControl] = [
            .south, .east, .west, .north, .start, .select,
            .dpadUp, .dpadDown, .dpadLeft, .dpadRight, .leftShoulder, .rightShoulder,
        ]
        XCTAssertEqual(Set(onFace.map(\.rawValue) + ["leftStick", "rightStick"]).subtracting(found), [])
    }
}
