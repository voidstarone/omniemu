import PlayerControl

public extension HeldInput {
    /// The same for a view that is shown at `picture` within the one this was
    /// measured in. Beside that picture, places are further out than 1.
    func seen(in picture: PicturePlacement) -> HeldInput {
        func seen(_ point: ScreenPoint) -> ScreenPoint {
            let place = (SIMD2(point.x, point.y) - picture.center) / picture.extent
            return ScreenPoint(x: place.x, y: place.y)
        }
        var input = self
        let aim = seen(ScreenPoint(x: aimX, y: aimY))
        (input.aimX, input.aimY) = (aim.x, aim.y)
        input.finger = finger.map(seen)
        return input
    }
}
