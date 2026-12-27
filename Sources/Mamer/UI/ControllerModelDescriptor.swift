import Foundation

/// How far a model turns to show a control, in degrees.
struct ControllerViewAngle: Hashable, Sendable {
    var yaw: Double = 0
    var pitch: Double = 0
}

/// Everything `ControllerModelView` needs to show one controller. Adding a
/// controller means adding a descriptor and its model file; the view does
/// not change. Models are built by Scripts/controller-models.
struct ControllerModelDescriptor: Equatable, Sendable {
    struct Control: Equatable, Sendable {
        let id: String
        /// What is printed on, or commonly said for, the control.
        let label: String
        /// Nodes of the model that make up the control.
        let nodeNames: [String]
        /// Pose that brings the control into view when it is selected; nil
        /// when it can be seen from the model's resting pose.
        var viewAngle: ControllerViewAngle?
        var kind = Kind.button
        /// Done with the whole controller, such as shaking it. The nodes
        /// only say where it is shown: a click on them may be meant for
        /// any control nearby.
        var isMotion = false

        enum Kind: Sendable {
            case button
            case stick
            /// A stick that also clicks when pushed in.
            case pressableStick
            /// The same on a player's own pad, whose input ids are
            /// `PadControl` raw values ("leftStickUp").
            case gamepadStick
            /// Turned one way or the other: a steering wheel, a dial.
            case turn
        }

        /// What a player can do with the control. A button is one input
        /// with the control's own id; a stick has one per direction.
        var inputs: [Input] {
            let directions = ["up", "down", "left", "right"]
            switch kind {
            case .button:
                return [Input(id: id, label: label)]
            case .stick:
                return directions.map { Input(id: "\(id).\($0)", label: "\(label) \($0)") }
            case .pressableStick:
                return (directions + ["press"]).map { Input(id: "\(id).\($0)", label: "\(label) \($0)") }
            case .gamepadStick:
                return (directions + ["press"]).map { Input(id: id + $0.capitalized, label: "\(label) \($0)") }
            case .turn:
                return ["left", "right"].map { Input(id: "\(id).\($0)", label: "\(label) \($0)") }
            }
        }
    }

    struct Input: Equatable, Sendable {
        let id: String
        let label: String
    }

    let displayName: String
    /// USDZ file in the app's resources, without the extension.
    let resourceName: String
    let controls: [Control]
    /// Pose the model is first shown in.
    var restAngle = ControllerViewAngle()

    func control(id: String) -> Control? {
        controls.first { $0.id == id }
    }

    /// The control an input belongs to.
    func control(forInputID id: String) -> Control? {
        controls.first { control in control.inputs.contains { $0.id == id } }
    }
}

extension ControllerModelDescriptor {
    static let xboxPad = gamepad(
        displayName: "Xbox-style gamepad",
        resourceName: "pad_xbox",
        faceNodes: ["button_south", "button_east", "button_west", "button_north"],
        labels: GamepadLabels(
            face: ["A", "B", "X", "Y"], shoulders: ["LB", "RB"], triggers: ["LT", "RT"], select: "View", start: "Menu"
        )
    )

    static let dualShock4 = gamepad(
        displayName: "DualShock 4",
        resourceName: "pad_ds4",
        faceNodes: playStationFaceNodes,
        labels: playStationLabels(select: "Share")
    )

    static let dualSense = gamepad(
        displayName: "DualSense",
        resourceName: "pad_dualsense",
        faceNodes: playStationFaceNodes,
        labels: playStationLabels(select: "Create")
    )

    private static let playStationFaceNodes = ["button_cross", "button_circle", "button_square", "button_triangle"]

    private static func playStationLabels(select: String) -> GamepadLabels {
        GamepadLabels(
            face: ["Cross", "Circle", "Square", "Triangle"], shoulders: ["L1", "R1"], triggers: ["L2", "R2"],
            select: select, start: "Options"
        )
    }

    /// What is printed on a gamepad. Face buttons go south, east, west,
    /// north; pairs go left, right.
    private struct GamepadLabels {
        let face: [String]
        let shoulders: [String]
        let triggers: [String]
        let select: String
        let start: String
    }

    /// A modern twin-stick pad. The ids of its inputs are `PadControl` raw
    /// values, so a stick is called "leftStick" and splits into
    /// "leftStickUp", "leftStickPress" and so on.
    private static func gamepad(
        displayName: String, resourceName: String, faceNodes: [String], labels: GamepadLabels
    ) -> ControllerModelDescriptor {
        let topEdge = ControllerViewAngle(pitch: 50)
        func control(_ control: PadControl, _ label: String, _ node: String, _ angle: ControllerViewAngle? = nil) -> Control {
            Control(id: control.rawValue, label: label, nodeNames: [node], viewAngle: angle)
        }
        let face = zip([PadControl.south, .east, .west, .north], zip(labels.face, faceNodes)).map {
            control($0, $1.0, $1.1)
        }
        return ControllerModelDescriptor(
            displayName: displayName,
            resourceName: resourceName,
            controls: face + [
                control(.leftShoulder, labels.shoulders[0], "shoulder_left", topEdge),
                control(.rightShoulder, labels.shoulders[1], "shoulder_right", topEdge),
                control(.leftTrigger, labels.triggers[0], "trigger_left", topEdge),
                control(.rightTrigger, labels.triggers[1], "trigger_right", topEdge),
                Control(id: "leftStick", label: "Left stick", nodeNames: ["stick_left"], kind: .gamepadStick),
                Control(id: "rightStick", label: "Right stick", nodeNames: ["stick_right"], kind: .gamepadStick),
                control(.select, labels.select, "button_select"),
                control(.start, labels.start, "button_start"),
                control(.dpadUp, "D-pad up", "dpad_up"),
                control(.dpadDown, "D-pad down", "dpad_down"),
                control(.dpadLeft, "D-pad left", "dpad_left"),
                control(.dpadRight, "D-pad right", "dpad_right"),
            ]
        )
    }

    /// Retro Shooter RS3 Reaper; control ids are those of
    /// `RS3ReaperProfile.controls`. The gun has one directional control,
    /// the round thumb pad, listed in the profile as the d-pad, so the
    /// profile's separate "stick" has no part here. The slider on the right
    /// side sets the recoil motor and sends nothing, so it is not a control.
    static let rs3Reaper = ControllerModelDescriptor(
        displayName: "Retro Shooter RS3 Reaper",
        resourceName: "gun_rs3_reaper",
        controls: [
            Control(id: "slide", label: "Motorized slide", nodeNames: ["slide", "slide_vents"]),
            Control(id: "dpad", label: "D-pad", nodeNames: ["thumb_pad"]),
            Control(id: "trigger", label: "Trigger", nodeNames: ["trigger"]),
            Control(id: "sideButton", label: "Side button", nodeNames: ["grip_button_left", "grip_button_right"]),
            Control(id: "reloadButton", label: "Front barrel button", nodeNames: ["barrel_front"]),
            Control(id: "auxHoldButton", label: "Rear barrel button", nodeNames: ["barrel_rear"]),
            Control(
                id: "magazineButton", label: "Magazine button", nodeNames: ["magazine"],
                viewAngle: ControllerViewAngle(yaw: 15, pitch: -45)
            ),
            Control(
                id: "dipSwitch", label: "DIP switch", nodeNames: ["dip_switch"],
                viewAngle: ControllerViewAngle(yaw: 10, pitch: -60)
            ),
            Control(
                id: "leds", label: "Ammo LEDs",
                nodeNames: ["left", "right"].flatMap { side in (1...5).map { "led_\(side)_\($0)" } }
            ),
        ]
    )
}
