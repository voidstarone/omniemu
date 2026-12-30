import XCTest
@testable import LibretroPlayerLib

final class CabinetControlsTests: XCTestCase {
    private let view = CGSize(width: 960, height: 1080)

    private func parts(_ seat: PlayerSeat, _ controls: CabinetControls = CabinetControls()) throws -> [CabinetPartPlacement] {
        try XCTUnwrap(TwinCabinetArt.twinRacer.framing(for: seat, coinSlots: 0)).parts(controls: controls, in: view)
    }

    private func wheel(_ seat: PlayerSeat, steering: Double = 0) throws -> CabinetPartPlacement {
        try XCTUnwrap(parts(seat, CabinetControls(steering: steering, shifter: 0)).last)
    }

    private func stick(shifter: Double) throws -> CabinetPartPlacement {
        try XCTUnwrap(parts(.left, CabinetControls(steering: 0, shifter: shifter)).first)
    }

    func testAPadSteersAndShiftsAsTheGameReadsIt() {
        var analog = AnalogState()
        analog.left.x = -0.5
        XCTAssertEqual(CabinetControls(pad: JoypadState(), analog: analog), CabinetControls(steering: -0.5, shifter: 0))
        XCTAssertEqual(CabinetControls(pad: JoypadState([.right]), analog: analog).steering, 1, "the D-pad goes first")
        XCTAssertEqual(CabinetControls(pad: JoypadState([.r]), analog: analog).shifter, 1)
        XCTAssertEqual(CabinetControls(pad: JoypadState([.l]), analog: analog).shifter, -1)
        XCTAssertEqual(CabinetControls(pad: JoypadState([.l, .r]), analog: analog).shifter, 0)
    }

    func testTheControlsFollowTheHandsWithoutJumping() {
        let held = CabinetControls(steering: 1, shifter: -1)
        var shown = CabinetControls()
        shown.follow(held, for: 1.0 / 60)
        XCTAssertGreaterThan(shown.steering, 0.1)
        XCTAssertLessThan(shown.steering, 0.9)
        for _ in 0 ..< 30 { shown.follow(held, for: 1.0 / 60) }
        XCTAssertEqual(shown.steering, 1, accuracy: 0.001)
        XCTAssertEqual(shown.shifter, -1, accuracy: 0.001)
    }

    func testEachPlayerHasTheirOwnWheelBelowTheScreen() throws {
        XCTAssertEqual(try wheel(.left).picture, "twin_racer_wheel_1")
        XCTAssertEqual(try wheel(.right).picture, "twin_racer_wheel_2")
        for seat in [PlayerSeat.left, .right] {
            let framing = try XCTUnwrap(TwinCabinetArt.twinRacer.framing(for: seat, coinSlots: 0))
            let screen = framing.placement(aspectRatio: 4.0 / 3, in: view)
            XCTAssertEqual(framing.partPictures, try parts(seat).map(\.picture))
            for corner in try parts(seat).flatMap(\.corners) {
                XCTAssertLessThan(abs(corner.place.x), 1)
                XCTAssertGreaterThan(corner.place.y, screen.center.y + screen.extent.y)
            }
        }
    }

    func testTheWheelTurnsTheWayThePlayerSteers() throws {
        let straight = try wheel(.left).corners, right = try wheel(.left, steering: 0.2).corners
        XCTAssertGreaterThan(right[0].place.x, straight[0].place.x, "the top goes right")
        XCTAssertGreaterThan(right[1].place.y, straight[1].place.y, "the right side goes down")
        XCTAssertGreaterThan(straight[0].distance, straight[2].distance, "it leans back")
    }

    func testTheStickShowsThePoseOfItsGear() throws {
        XCTAssertEqual(try stick(shifter: -1).corners[0].source.x, 0)
        XCTAssertEqual(try stick(shifter: 0).corners[0].source.x, 3.0 / 7, accuracy: 1e-9)
        XCTAssertEqual(try stick(shifter: 1).corners[1].source.x, 1, accuracy: 1e-9)
    }

    func testCabinetsWithoutPartsHaveNone() throws {
        let framing = try XCTUnwrap(SoloCabinetArt.upright.framing(for: .sole, coinSlots: 1))
        XCTAssertEqual(framing.parts(controls: CabinetControls(), in: view), [])
        XCTAssertEqual(framing.partPictures, [])
    }
}
