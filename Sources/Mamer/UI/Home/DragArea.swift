import AppKit
import SwiftUI

/// Tells clicks on a cover from drags. An AppKit view, which gets every mouse
/// event of a drag whatever SwiftUI has around it.
struct DragArea: NSViewRepresentable {
    let onClick: () -> Void
    /// How far the pointer is from where it went down; positive is right and
    /// down.
    let onDrag: (CGSize) -> Void
    /// Where the drag would have come to rest.
    let onDragEnd: (CGSize) -> Void

    func makeNSView(context: Context) -> DragAreaView { DragAreaView() }

    func updateNSView(_ view: DragAreaView, context: Context) {
        view.onClick = onClick
        view.onDrag = onDrag
        view.onDragEnd = onDragEnd
    }
}

final class DragAreaView: NSView {
    /// Less is a click with an unsteady hand.
    private static let minimumDistance: CGFloat = 4
    /// Seconds of the last speed a drag goes on for.
    private static let glide: CGFloat = 0.15

    var onClick: () -> Void = {}
    var onDrag: (CGSize) -> Void = { _ in }
    var onDragEnd: (CGSize) -> Void = { _ in }

    private var start = NSPoint.zero
    private var last: (time: TimeInterval, distance: CGSize)?
    /// Points per second.
    private var speed = CGSize.zero

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        last = nil
        speed = .zero
    }

    override func mouseDragged(with event: NSEvent) {
        let distance = distance(of: event)
        guard last != nil || hypot(distance.width, distance.height) >= Self.minimumDistance else { return }
        if let last, event.timestamp > last.time {
            let time = event.timestamp - last.time
            speed = CGSize(
                width: (distance.width - last.distance.width) / time, height: (distance.height - last.distance.height) / time
            )
        }
        last = (event.timestamp, distance)
        onDrag(distance)
    }

    override func mouseUp(with event: NSEvent) {
        guard let last else { return onClick() }
        self.last = nil
        // Held still before letting go, it stays where it is.
        let glide = event.timestamp - last.time < 0.1 ? Self.glide : 0
        onDragEnd(CGSize(
            width: last.distance.width + speed.width * glide, height: last.distance.height + speed.height * glide
        ))
    }

    private func distance(of event: NSEvent) -> CGSize {
        CGSize(width: event.locationInWindow.x - start.x, height: start.y - event.locationInWindow.y)
    }
}
