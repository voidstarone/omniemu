import AppKit
import GunCalibrationLib

/// Schematic side view of the RS3 Reaper with every control called out.
/// Drawing is deliberately schematic, not a rendering: the point is that
/// each labeled control maps to the table next to it, not that the shape
/// is photorealistic. Control anchors live in a static table so the
/// Controllers tab can keep its control list in the same order.
final class ReaperLayoutView: NSView {
    /// Where each control's leader line ends on the drawing, in view
    /// coordinates (the view has a fixed intrinsic size).
    struct Anchor {
        let controlID: String
        let point: CGPoint
    }

    /// Anchor points, ordered to match RS3ReaperProfile.controls so the
    /// callout column reads top to bottom.
    static let anchors: [Anchor] = [
        Anchor(controlID: "slide", point: CGPoint(x: 175, y: 148)),
        Anchor(controlID: "dpad", point: CGPoint(x: 295, y: 138)),
        Anchor(controlID: "trigger", point: CGPoint(x: 240, y: 88)),
        Anchor(controlID: "sideButton", point: CGPoint(x: 262, y: 118)),
        Anchor(controlID: "reloadButton", point: CGPoint(x: 248, y: 132)),
        Anchor(controlID: "auxHoldButton", point: CGPoint(x: 205, y: 152)),
        Anchor(controlID: "magazineButton", point: CGPoint(x: 288, y: 52)),
        Anchor(controlID: "stick", point: CGPoint(x: 112, y: 78)),
        Anchor(controlID: "dipSwitch", point: CGPoint(x: 185, y: 72)),
        Anchor(controlID: "leds", point: CGPoint(x: 172, y: 108)),
    ]

    /// Leader lines run from each anchor to this column, where the
    /// control name is drawn.
    private let labelX: CGFloat = 320

    override var intrinsicContentSize: NSSize {
        NSSize(width: 480, height: 240)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        // Gun body: barrel pointing left, rear grip on the right.
        let bodyColor = NSColor.controlAccentColor.withAlphaComponent(0.35)
        let outlineColor = NSColor.controlAccentColor

        func fill(_ path: NSBezierPath, color: NSColor) {
            color.setFill()
            path.fill()
        }

        // Barrel.
        let barrel = NSBezierPath(roundedRect: NSRect(x: 24, y: 104, width: 58, height: 16), xRadius: 3, yRadius: 3)
        fill(barrel, color: bodyColor)
        outlineColor.setStroke()
        barrel.lineWidth = 1.5
        barrel.stroke()

        // Body.
        let body = NSBezierPath(roundedRect: NSRect(x: 70, y: 92, width: 235, height: 44), xRadius: 6, yRadius: 6)
        fill(body, color: bodyColor)
        body.stroke()

        // Motorized slide on top of the body.
        let slide = NSBezierPath(roundedRect: NSRect(x: 96, y: 136, width: 170, height: 15), xRadius: 4, yRadius: 4)
        fill(slide, color: NSColor.secondaryLabelColor.withAlphaComponent(0.35))
        NSColor.secondaryLabelColor.setStroke()
        slide.lineWidth = 1
        slide.stroke()

        // Rear grip, angled behind the body.
        let grip = NSBezierPath()
        grip.move(to: NSPoint(x: 268, y: 92))
        grip.line(to: NSPoint(x: 308, y: 92))
        grip.line(to: NSPoint(x: 316, y: 40))
        grip.line(to: NSPoint(x: 278, y: 40))
        grip.close()
        fill(grip, color: bodyColor)
        grip.stroke()

        // Front grip under the barrel/body joint.
        let frontGrip = NSBezierPath(roundedRect: NSRect(x: 86, y: 48, width: 46, height: 46), xRadius: 6, yRadius: 6)
        fill(frontGrip, color: bodyColor)
        frontGrip.stroke()

        // Trigger guard + trigger.
        let guardPath = NSBezierPath()
        guardPath.move(to: NSPoint(x: 222, y: 92))
        guardPath.line(to: NSPoint(x: 222, y: 66))
        guardPath.line(to: NSPoint(x: 258, y: 66))
        guardPath.line(to: NSPoint(x: 258, y: 92))
        NSColor.secondaryLabelColor.setStroke()
        guardPath.lineWidth = 1.5
        guardPath.stroke()
        let trigger = NSBezierPath(roundedRect: NSRect(x: 234, y: 74, width: 10, height: 20), xRadius: 4, yRadius: 4)
        fill(trigger, color: outlineColor)

        // Control widgets: small circles for buttons, five LEDs in a row.
        func circle(center: NSPoint, radius: CGFloat, color: NSColor) {
            let path = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            fill(path, color: color)
        }

        // Ammo LEDs (5 per side; side view shows the row).
        for i in 0..<5 {
            circle(center: NSPoint(x: 148 + CGFloat(i) * 11, y: 108), radius: 3.5,
                   color: i < 3 ? NSColor.systemOrange : NSColor.systemRed)
        }
        // D-pad (rear grip thumb position).
        circle(center: NSPoint(x: 295, y: 138), radius: 11, color: outlineColor.withAlphaComponent(0.5))
        // Small handle button above the trigger.
        circle(center: NSPoint(x: 248, y: 132), radius: 6, color: outlineColor.withAlphaComponent(0.5))
        // Aux/hold button at the rear of the slide (key 6 on the
        // cabinet's guns; the manual calls it the 8-key button).
        circle(center: NSPoint(x: 205, y: 143), radius: 5, color: outlineColor.withAlphaComponent(0.5))
        // Side button on the body.
        circle(center: NSPoint(x: 262, y: 118), radius: 5, color: outlineColor.withAlphaComponent(0.5))
        // Stick on the front grip.
        circle(center: NSPoint(x: 112, y: 78), radius: 9, color: outlineColor.withAlphaComponent(0.5))
        // Magazine button at the bottom of the rear grip.
        circle(center: NSPoint(x: 288, y: 52), radius: 7, color: outlineColor.withAlphaComponent(0.5))
        // DIP switch block under the body.
        let dip = NSBezierPath(roundedRect: NSRect(x: 176, y: 64, width: 18, height: 12), xRadius: 2, yRadius: 2)
        fill(dip, color: NSColor.systemGreen.withAlphaComponent(0.7))

        // Callouts: leader line + control name at the label column.
        let nameAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        for anchor in Self.anchors {
            let line = NSBezierPath()
            line.move(to: anchor.point)
            line.line(to: NSPoint(x: labelX - 8, y: anchor.point.y))
            line.line(to: NSPoint(x: labelX - 4, y: anchor.point.y))
            NSColor.tertiaryLabelColor.setStroke()
            line.lineWidth = 1
            line.stroke()
            circle(center: anchor.point, radius: 2.5, color: outlineColor)

            let name = RS3ReaperProfile.controls.first { $0.id == anchor.controlID }?.name ?? anchor.controlID
            (name as NSString).draw(
                at: NSPoint(x: labelX, y: anchor.point.y - 6),
                withAttributes: nameAttributes
            )
        }

        // Rear label so the drawing reads as a Reaper even at a glance.
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .bold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        ("RS3 Reaper — side view" as NSString).draw(
            at: NSPoint(x: 24, y: 8),
            withAttributes: titleAttributes
        )
    }
}
