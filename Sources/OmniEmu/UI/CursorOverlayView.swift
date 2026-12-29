import AppKit

/// Draws one crosshair sprite per tracked cursor device (light guns,
/// mice, trackpads). Never intercepts mouse events itself; gun triggers
/// arrive via `MultiCursorController` and are mapped onto the grid by the
/// cabinet controller.
@MainActor
final class CursorOverlayView: NSView {
    var cursorStates: [CursorState] = [] {
        didSet { needsDisplay = true }
    }

    private var flashTimes: [UInt64: TimeInterval] = [:]
    private let uptime: () -> TimeInterval
    /// Stable sprite slot per device id, assigned on first sight. Keeping it
    /// keyed by id means attaching/detaching another device cannot recolor or
    /// relabel the remaining crosshairs.
    private var slotsByCursorID: [UInt64: Int] = [:]
    private var nextSlot = 0

    private static let palette: [NSColor] = [
        .systemRed, .systemCyan, .systemGreen, .systemYellow,
        .systemPurple, .systemOrange, .systemPink, .systemBlue,
    ]

    init(frame: NSRect, uptime: @escaping () -> TimeInterval) {
        self.uptime = uptime
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil // transparent to the system mouse
    }

    override func draw(_ dirtyRect: NSRect) {
        for cursor in cursorStates {
            let slot = slot(for: cursor.id)
            let color = Self.palette[slot % Self.palette.count]
            let center = NSPoint(x: cursor.x * bounds.width, y: (1 - cursor.y) * bounds.height)
            // The label follows the gun's own player switch when it has
            // been read; the slot number is only a fallback.
            let label = cursor.player.map { "P\($0)" } ?? "P\(slot + 1)"
            drawCursor(at: center, color: color, label: label)
            if let flash = flashTimes[cursor.id], uptime() - flash < 0.18 {
                drawFlash(at: center, color: color)
            }
        }
    }

    private func slot(for cursorID: UInt64) -> Int {
        if let slot = slotsByCursorID[cursorID] {
            return slot
        }
        let slot = nextSlot
        nextSlot += 1
        slotsByCursorID[cursorID] = slot
        return slot
    }

    /// Records a button press so the sprite flashes even after the armed
    /// flag is consumed.
    func noteTrigger(_ cursor: CursorState) {
        flashTimes[cursor.id] = uptime()
        needsDisplay = true
    }

    private func drawCursor(at center: NSPoint, color: NSColor, label: String) {
        let ring = NSBezierPath(ovalIn: NSRect(x: center.x - 14, y: center.y - 14, width: 28, height: 28))
        ring.lineWidth = 2.5
        color.withAlphaComponent(0.9).setStroke()
        ring.stroke()

        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: center.x - 24, y: center.y))
        cross.line(to: NSPoint(x: center.x - 6, y: center.y))
        cross.move(to: NSPoint(x: center.x + 6, y: center.y))
        cross.line(to: NSPoint(x: center.x + 24, y: center.y))
        cross.move(to: NSPoint(x: center.x, y: center.y - 24))
        cross.line(to: NSPoint(x: center.x, y: center.y - 6))
        cross.move(to: NSPoint(x: center.x, y: center.y + 6))
        cross.line(to: NSPoint(x: center.x, y: center.y + 24))
        cross.lineWidth = 2
        color.setStroke()
        cross.stroke()

        let dot = NSBezierPath(ovalIn: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
        color.setFill()
        dot.fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .bold),
            .foregroundColor: color,
        ]
        let text = label as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: center.x + 14, y: center.y - size.height / 2), withAttributes: attrs)
    }

    private func drawFlash(at center: NSPoint, color: NSColor) {
        let flash = NSBezierPath(ovalIn: NSRect(x: center.x - 20, y: center.y - 20, width: 40, height: 40))
        flash.lineWidth = 4
        color.withAlphaComponent(0.8).setStroke()
        flash.stroke()
    }
}
