import CoreGraphics
import Foundation

/// How a player holds the controls that a cabinet's picture shows.
public struct CabinetControls: Equatable, Sendable {
    /// From -1, all the way left, to 1.
    public private(set) var steering = 0.0
    /// From -1, the lower gear, to 1. The stick springs back to the middle.
    public private(set) var shifter = 0.0

    public init() {}

    init(steering: Double, shifter: Double) { (self.steering, self.shifter) = (steering, shifter) }

    /// As the arcade cores read a pad: the left stick steers, or else the
    /// D-pad does, and the shoulder buttons shift.
    public init(pad: JoypadState, analog: AnalogState) {
        func way(_ less: JoypadButton, _ more: JoypadButton) -> Double { (pad[more] ? 1 : 0) - (pad[less] ? 1 : 0) }
        steering = pad[.left] || pad[.right] ? way(.left, .right) : min(max(Double(analog.left.x), -1), 1)
        shifter = way(.l, .r)
    }

    /// Moves towards `held` for as long as `seconds`: hands take a moment, and
    /// a button has no way between.
    public mutating func follow(_ held: CabinetControls, for seconds: Double) {
        let share = 1 - exp(-seconds / Self.delay)
        steering += (held.steering - steering) * share
        shifter += (held.shifter - shifter) * share
    }

    private static let delay = 0.04
}

/// Something on a cabinet that moves as the player's own controls do. Sizes
/// are in the units of the script that renders it.
protocol MovingPart: Sendable {
    /// The file with its picture, for a player counted from 0.
    func picture(player: Int) -> String
    /// Beside the middle of the cabinet's picture.
    func shape(controls: CabinetControls, player: Int) -> PartShape
}

/// A part of a picture, and where its corners go: top left, top right, bottom
/// left and bottom right.
struct PartShape: Equatable, Sendable {
    struct Corner: Equatable, Sendable {
        /// To the right of the picture's middle, and below it.
        let place: SIMD2<Double>
        /// How far from the camera, 1 being the distance of the screens.
        var distance = 1.0
    }

    let corners: [Corner]
    /// Of the picture, whose own size is 1 by 1.
    var source = CGRect(x: 0, y: 0, width: 1, height: 1)
}

/// Where a part is drawn.
public struct CabinetPartPlacement: Equatable, Sendable {
    public struct Corner: Equatable, Sendable {
        /// In the view, as `PicturePlacement` has it.
        public let place: SIMD2<Double>
        public let distance: Double
        /// In the picture, from its top left.
        public let source: SIMD2<Double>
    }

    public let picture: String
    /// Top left, top right, bottom left, bottom right.
    public let corners: [Corner]
}

/// A wheel that leans back. Its picture is taken straight on, so that it can be
/// turned before it is tilted as the script's camera sees it.
struct SteeringWheelPart: MovingPart {
    /// The files' name without the player's number.
    let name: String
    /// From the middle of the cabinet's picture, to each side.
    let offset: Double
    let drop: Double
    let size: Double
    /// How far before the screens its middle is, and how far it leans back.
    let depth: Double
    let tilt: Double
    let cameraDistance: Double
    /// From the middle to all the way left or right.
    let lock: Double

    func picture(player: Int) -> String { "\(name)_\(player + 1)" }

    func shape(controls: CabinetControls, player: Int) -> PartShape {
        let turn = controls.steering * lock
        let nearer = 1 - depth / cameraDistance
        let middle = SIMD2(player == 0 ? -offset : offset, drop) * nearer
        let corners = [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { x, y in
            // Down is positive, so that a positive turn is clockwise.
            let across = (x * cos(turn) - y * sin(turn)) * size / 2
            let down = (x * sin(turn) + y * cos(turn)) * size / 2
            let distance = 1 - (depth + down * sin(tilt)) / cameraDistance
            return PartShape.Corner(place: (middle + SIMD2(across, down * cos(tilt))) / distance, distance: distance)
        }
        return PartShape(corners: corners)
    }
}

/// A stick whose poses are side by side in its picture, from the lower gear to
/// the higher.
struct GearStickPart: MovingPart {
    let name: String
    /// From the middle of the cabinet's picture to that of each player's screen.
    let offset: Double
    /// Of one pose, beside the middle of the screen.
    let frame: CGRect
    let poses: Int

    func picture(player: Int) -> String { "\(name)_\(player + 1)" }

    func shape(controls: CabinetControls, player: Int) -> PartShape {
        let pose = ((min(max(controls.shifter, -1), 1) + 1) / 2 * Double(poses - 1)).rounded()
        let frame = frame.offsetBy(dx: player == 0 ? -offset : offset, dy: 0)
        return PartShape(
            corners: [(frame.minX, frame.minY), (frame.maxX, frame.minY), (frame.minX, frame.maxY), (frame.maxX, frame.maxY)]
                .map { PartShape.Corner(place: SIMD2($0, $1)) },
            source: CGRect(x: pose / Double(poses), y: 0, width: 1 / Double(poses), height: 1)
        )
    }
}
