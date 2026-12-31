import AppKit
import PlayerControl

/// Which finger draws on a touch screen, and when two tap it. Pure.
struct FingerTracker {
    enum Change: Equatable {
        /// Where the finger is, as handed in; nil once it is lifted.
        case touch(CGPoint?)
        case twoFingerTap
    }

    /// Two fingers that land within this many seconds are a tap of two. Later
    /// ones are a palm.
    static let togetherWithin: TimeInterval = 0.2

    private var fingers: [AnyHashable: TimeInterval] = [:]
    /// The first one down.
    private var drawing: AnyHashable?

    var isTouched: Bool { !fingers.isEmpty }

    mutating func began(_ finger: AnyHashable, at point: CGPoint, time: TimeInterval) -> Change? {
        let isFirst = fingers.isEmpty
        fingers[finger] = time
        if isFirst {
            drawing = finger
            return .touch(point)
        }
        guard let first = drawing, let start = fingers[first], fingers.count == 2, time - start <= Self.togetherWithin else { return nil }
        // Neither draws until both are lifted.
        drawing = nil
        return .twoFingerTap
    }

    mutating func moved(_ finger: AnyHashable, to point: CGPoint) -> Change? { finger == drawing ? .touch(point) : nil }

    mutating func ended(_ finger: AnyHashable) -> Change? {
        fingers[finger] = nil
        guard finger == drawing else { return nil }
        drawing = nil
        return .touch(nil)
    }
}

/// Reads fingers on a Mac's touch screen as they land. Without a recognizer of
/// its own, a view gets what macOS makes of them for apps that only know mice:
/// clicks that are over before a game looks, and scrolling instead of lines.
@MainActor
final class FingerRecognizer: NSGestureRecognizer, NSGestureRecognizerDelegate {
    /// Told a place in the view the recognizer is on.
    var onChange: ((FingerTracker.Change) -> Void)?
    private var fingers = FingerTracker()
    private var lastPoint = NSPoint.zero

    init() {
        super.init(target: nil, action: nil)
        allowedTouchTypes = .direct
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Asked about mouse events only; those go to the view.
    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool { false }

    override func location(in view: NSView?) -> NSPoint { self.view?.convert(lastPoint, to: view) ?? lastPoint }

    override func touchesBegan(with event: NSEvent) {
        for touch in touches(.began, of: event) {
            tell(fingers.began(AnyHashable(touch.identity.hash), at: place(of: touch), time: event.timestamp))
        }
        state = state == .possible ? .began : .changed
    }

    override func touchesMoved(with event: NSEvent) {
        for touch in touches(.moved, of: event) { tell(fingers.moved(AnyHashable(touch.identity.hash), to: place(of: touch))) }
        state = .changed
    }

    override func touchesEnded(with event: NSEvent) { lift(touches(.ended, of: event), then: .ended) }
    override func touchesCancelled(with event: NSEvent) { lift(touches(.cancelled, of: event), then: .cancelled) }

    override func reset() {
        super.reset()
        guard fingers.isTouched else { return }
        fingers = FingerTracker()
        onChange?(.touch(nil))
    }

    private func lift(_ touches: Set<NSTouch>, then end: NSGestureRecognizer.State) {
        for touch in touches { tell(fingers.ended(AnyHashable(touch.identity.hash))) }
        state = fingers.isTouched ? .changed : end
    }

    private func touches(_ phase: NSTouch.Phase, of event: NSEvent) -> Set<NSTouch> {
        event.touches(matching: phase, in: view).filter { $0.type == .direct }
    }

    private func place(of touch: NSTouch) -> CGPoint {
        lastPoint = touch.location(in: view)
        return lastPoint
    }

    private func tell(_ change: FingerTracker.Change?) {
        if let change { onChange?(change) }
    }
}
