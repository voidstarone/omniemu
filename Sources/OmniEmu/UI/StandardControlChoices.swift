import Foundation

/// OmniEmu's built-in docked controllers. The one place that names them:
/// register a new controller here.
extension ControlChoiceCatalog {
    static let standard = ControlChoiceCatalog(choices: [
        ControlChoice(id: "lightGun", title: String(localized: "Light Gun"), filter: LightGunFilter(), prop: LightGunProp()),
        ControlChoice(id: "fightStick", title: String(localized: "Fight Stick"), filter: ControllerKindFilter(kind: .fightPad), prop: FightStickProp()),
        ControlChoice(id: "gamepad", title: String(localized: "Gamepad"), filter: ControllerKindFilter(kind: .gamepad), prop: GamepadProp()),
        ControlChoice(id: "drivingWheel", title: String(localized: "Driving Wheel"), filter: ControllerKindFilter(kind: .wheel), prop: DrivingWheelProp()),
        ControlChoice(id: "flightStick", title: String(localized: "Flight Stick"), filter: ControllerKindFilter(kind: .flightStick), prop: FlightStickProp()),
    ])
}
