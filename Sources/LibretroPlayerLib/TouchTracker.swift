import PlayerControl

/// Turns what a finger or the mouse does to a view into what a console's touch
/// screen feels. A touch begins on that screen or not at all, and one that
/// slides off its edge stays at the edge until it is lifted.
public struct TouchTracker: Sendable {
    /// In frames. A tap can be over before the game looks, and games look
    /// twice to be sure of one.
    static let shortestTouch = 3

    private var point: ScreenPoint?
    private var isDown = false
    /// It went down since the last frame.
    private var isNew = false
    private var isOnScreen = false
    private var framesLeft = 0
    private var wasFelt = false

    public init() {}

    /// - Parameter point: where the view is touched; nil for nowhere.
    public mutating func take(_ point: ScreenPoint?) {
        if let point {
            if !isDown { isNew = true }
            self.point = point
        }
        isDown = point != nil
    }

    /// Call once per frame. `picture` is where the view shows the picture.
    public mutating func nextFrame(_ arrangement: ScreenArrangement, at picture: PicturePlacement) -> TouchState {
        // Without a moment in between, two quick taps would feel like one.
        if isNew, wasFelt {
            wasFelt = false
            framesLeft = 0
            return TouchState()
        }
        guard let point, let screen = arrangement.pieces.first(where: \.isTouchScreen) else {
            isNew = false
            wasFelt = false
            return TouchState()
        }
        let place = screen.placement(in: picture)
        let onScreen = (SIMD2(point.x, point.y) - place.center) / place.extent
        if isNew {
            isNew = false
            isOnScreen = abs(onScreen.x) <= 1 && abs(onScreen.y) <= 1
            framesLeft = Self.shortestTouch
        }
        wasFelt = isOnScreen && (isDown || framesLeft > 0)
        framesLeft = max(framesLeft - 1, 0)
        guard wasFelt else { return TouchState() }
        // The edge itself is not on the screen any more.
        let kept = onScreen.clamped(lowerBound: SIMD2(repeating: -0.999), upperBound: SIMD2(repeating: 0.999))
        let source = SIMD2(Double(screen.source.midX), Double(screen.source.midY)) * 2 - 1
        let whole = source + kept * SIMD2(Double(screen.source.width), Double(screen.source.height))
        return TouchState(x: whole.x, y: whole.y, isPressed: true)
    }
}
