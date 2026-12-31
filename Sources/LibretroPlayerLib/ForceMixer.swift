import PlayerControl

/// Makes what the players feel out of what the game does and what they set.
public struct ForceMixer: Sendable {
    /// For the wheel of an arcade cabinet.
    public var forceFeedback: ForceFeedback
    /// For the motors in a console's controllers.
    public var vibration: ForceFeedback

    public init(forceFeedback: ForceFeedback, vibration: ForceFeedback) {
        self.forceFeedback = forceFeedback
        self.vibration = vibration
    }

    /// By player.
    /// - Parameter wheel: nil without one. The first player steers it, and
    ///   some cores also tell of it as a shake, which would be twice.
    public func forces(wheel: WheelForces?, shakes: [Double]) -> [WheelForces] {
        let shakes = vibration == .off ? [] : shakes.map { WheelForces(shake: $0).scaled(by: vibration.share) }
        guard let wheel else { return shakes }
        return [forceFeedback == .off ? .none : wheel.scaled(by: forceFeedback.share)] + shakes.dropFirst()
    }
}
