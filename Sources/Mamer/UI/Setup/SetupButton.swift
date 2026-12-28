import AppKit

/// The setup assistant's glossy push button.
@MainActor
final class SetupButton: NSButton {
    enum Tint {
        case gray, blue, green

        var color: NSColor {
            switch self {
            case .gray: NSColor(white: 0.36, alpha: 1)
            case .blue: NSColor(red: 0.13, green: 0.38, blue: 0.80, alpha: 1)
            case .green: NSColor(red: 0.20, green: 0.55, blue: 0.20, alpha: 1)
            }
        }
    }

    static let size = NSSize(width: 103, height: 23)
    private static let radius: CGFloat = 4

    private let tint: Tint

    init(title: String, tint: Tint) {
        self.tint = tint
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        self.title = title
        isBordered = false
        setButtonType(.momentaryPushIn)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func draw(_ dirtyRect: NSRect) {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.radius, yRadius: Self.radius)
        let color = isEnabled ? tint.color : Tint.gray.color.withAlphaComponent(0.4)
        let top = color.blended(withFraction: isHighlighted ? 0 : 0.3, of: .white) ?? color
        let bottom = color.blended(withFraction: isHighlighted ? 0.4 : 0.15, of: .black) ?? color
        NSGradient(starting: top, ending: bottom)?.draw(in: shape, angle: isFlipped ? 90 : -90)
        NSColor.black.withAlphaComponent(0.6).setStroke()
        shape.stroke()

        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1 : 0.4),
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Self.radius, yRadius: Self.radius).fill()
    }

    override var focusRingMaskBounds: NSRect { bounds }
}
