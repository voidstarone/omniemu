import Foundation

/// Mamer's built-in docked controllers. The one place that names them:
/// register a new controller here.
extension ControlChoiceCatalog {
    static let standard = ControlChoiceCatalog(choices: [
        ControlChoice(id: "lightGun", title: "Light Gun", filter: LightGunFilter(), prop: LightGunProp()),
        ControlChoice(id: "fightStick", title: "Fight Stick", filter: ControllerKindFilter(kind: .fightPad), prop: FightStickProp()),
        ControlChoice(id: "gamepad", title: "Gamepad", filter: ControllerKindFilter(kind: .gamepad), prop: GamepadProp()),
        ControlChoice(id: "drivingWheel", title: "Driving Wheel", filter: ControllerKindFilter(kind: .wheel), prop: DrivingWheelProp()),
        ControlChoice(id: "flightStick", title: "Flight Stick", filter: ControllerKindFilter(kind: .flightStick), prop: FlightStickProp()),
    ])
}
