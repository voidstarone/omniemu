import AppKit

/// Fills itself with a colour and may have a border. Unlike colours set on a
/// layer, these follow the appearance.
@MainActor
class FilledView: NSView {
    var fill: NSColor? { didSet { needsDisplay = true } }
    var borderColor: NSColor? { didSet { needsDisplay = true } }
    var borderWidth: CGFloat = 0 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 0 { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    convenience init(fill: NSColor) {
        self.init(frame: .zero)
        self.fill = fill
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var wantsUpdateLayer: Bool { true }

    /// Runs again when the appearance changes, with the new one in force.
    override func updateLayer() {
        layer?.backgroundColor = fill?.cgColor
        layer?.borderColor = borderColor?.cgColor
        layer?.borderWidth = borderWidth
        layer?.cornerRadius = cornerRadius
    }
}
