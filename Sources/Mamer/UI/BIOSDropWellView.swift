import AppKit

/// Invites the user to drag in BIOS files: says which, and links to a page
/// on how to get them.
@MainActor
final class BIOSDropWellView: NSView {
    let dropView = FileDropView()

    init(_ well: PlatformPlayerGuide.Well, onDrop: @escaping ([URL]) -> Void) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        dropView.translatesAutoresizingMaskIntoConstraints = false
        dropView.cornerRadius = Self.cornerRadius
        dropView.canAccept = { !$0.isEmpty }
        dropView.onDrop = { urls in
            guard !urls.isEmpty else { return false }
            onDrop(urls)
            return true
        }
        PrefsLayout.pin(dropView, to: self, inset: 0)

        let icon = NSImageView(image: NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 22, weight: .regular)
        icon.contentTintColor = .secondaryLabelColor
        icon.unregisterDraggedTypes()
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let texts = PrefsLayout.column(spacing: 4)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(well.title), to: texts)
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(well.text), to: texts)
        if let link = well.link { PrefsLayout.addFullWidth(PrefsLayout.linkLabel(link), to: texts) }
        let row = NSStackView(views: [icon, texts])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.pin(row, to: dropView, inset: 12)
        // As high as the text, no higher. Without a width, the text wraps
        // as if the row were narrow.
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: Self.iconWidth),
            texts.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -(Self.iconWidth + row.spacing)),
            dropView.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.bottomAnchor.constraint(equalTo: dropView.bottomAnchor, constant: -12),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(well.title)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private static let cornerRadius: CGFloat = 8
    private static let iconWidth: CGFloat = 28

    /// Drawn, so that the colours follow the appearance.
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSColor.quaternarySystemFill.setFill()
        path.fill()
        NSColor.tertiaryLabelColor.setStroke()
        path.lineWidth = 1.5
        path.setLineDash([6, 4], count: 2, phase: 0)
        path.stroke()
    }
}
