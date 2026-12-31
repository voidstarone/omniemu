import AppKit

/// The scrolling list of a controller's inputs, each with a field naming
/// what works it. Layout and measurements follow OpenEmu's controls pane
/// (see OpenEmu-LICENSE.txt).
@MainActor
final class ControlsListView: NSView {
    /// What a field shows.
    struct Assignment: Equatable {
        var text = ""
        /// Differs from the layout this one starts from.
        var isChanged = false
    }

    /// Fired when a field is clicked, chosen or not.
    var onClick: ((ConsoleInput) -> Void)?
    /// Commands for a field's context menu.
    var makeMenu: ((ConsoleInput) -> NSMenu?)?

    private struct Line {
        let label: NSTextField
        /// Nil for headlines.
        let field: ControlFieldButton?
    }

    private var lines: [Line] = []
    private(set) var list = ControlList(inputs: [])
    private let footerLabel = ControlsListView.label("", size: 11.5, alignment: .left)
    private var footer: NSView?

    private enum Metrics {
        static let margin: CGFloat = 16
        static let rightMargin: CGFloat = 14
        static let rowHeight: CGFloat = 24
        static let rowSpacing: CGFloat = 9
        static let labelSpacing: CGFloat = 5
        static let fieldWidth: CGFloat = 116
    }

    override var isFlipped: Bool { true }

    func show(_ newList: ControlList) {
        guard newList != list else { return }
        list = newList
        for line in lines {
            line.label.removeFromSuperview()
            line.field?.removeFromSuperview()
        }
        lines = newList.groups.flatMap { group in
            let headline = group.headline.map { [Line(label: Self.label($0, size: 11.5, alignment: .left), field: nil)] }
            return (headline ?? []) + group.rows.map(makeLine)
        }
        for line in lines {
            addSubview(line.label)
            line.field.map(addSubview)
        }
        fitContent()
        scroll(.zero)
        enclosingScrollView?.flashScrollers()
    }

    /// Puts something else to set below the inputs, under a headline; nil
    /// takes it away.
    func showFooter(_ view: NSView?, headline: String = "") {
        footerLabel.stringValue = headline
        guard view !== footer else { return }
        footer?.removeFromSuperview()
        footerLabel.removeFromSuperview()
        footer = view
        if let view {
            addSubview(footerLabel)
            addSubview(view)
        }
        fitContent()
    }

    func scrollToFooter() {
        if let footer { scrollToCentre(footer) }
    }

    private func fitContent() {
        setFrameSize(NSSize(width: frame.width, height: contentHeight))
        needsLayout = true
    }

    func update(selected: ConsoleInput?, scrollsToChoice: Bool, assignment: (ConsoleInput) -> Assignment) {
        for field in lines.compactMap(\.field) {
            field.assignment = assignment(field.input)
            let isNewlyChosen = field.input == selected && !field.isChosen
            field.isChosen = field.input == selected
            if isNewlyChosen, scrollsToChoice { scrollToCentre(field) }
        }
    }

    private func makeLine(_ row: ControlList.Row) -> Line {
        let field = ControlFieldButton(input: row.input)
        field.target = self
        field.action = #selector(fieldClicked(_:))
        field.makeMenu = { [weak self] in self?.makeMenu?(row.input) }
        return Line(label: Self.label(row.label + ":", size: 11, alignment: .right), field: field)
    }

    private static func label(_ text: String, size: CGFloat, alignment: NSTextAlignment) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size)
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    @objc private func fieldClicked(_ sender: ControlFieldButton) {
        onClick?(sender.input)
    }

    // MARK: - Layout

    private var contentHeight: CGFloat {
        let count = CGFloat(lines.count + (footer == nil ? 0 : 2))
        return count * Metrics.rowHeight + Swift.max(count - 1, 0) * Metrics.rowSpacing + 2 * Metrics.margin
    }

    override func layout() {
        super.layout()
        var y = Metrics.margin
        let fieldX = bounds.width - Metrics.rightMargin - Metrics.fieldWidth
        for line in lines {
            let height = line.label.intrinsicContentSize.height
            let right = line.field == nil ? bounds.width - Metrics.rightMargin : fieldX - Metrics.labelSpacing
            line.label.frame = NSRect(
                x: Metrics.margin, y: y + (Metrics.rowHeight - height) / 2,
                width: right - Metrics.margin, height: height
            )
            line.field?.frame = NSRect(x: fieldX, y: y, width: Metrics.fieldWidth, height: Metrics.rowHeight)
            y += Metrics.rowHeight + Metrics.rowSpacing
        }
        guard let footer else { return }
        let width = bounds.width - Metrics.margin - Metrics.rightMargin, height = footerLabel.intrinsicContentSize.height
        footerLabel.frame = NSRect(x: Metrics.margin, y: y + (Metrics.rowHeight - height) / 2, width: width, height: height)
        y += Metrics.rowHeight + Metrics.rowSpacing
        footer.frame = NSRect(x: Metrics.margin, y: y, width: width, height: Metrics.rowHeight)
    }

    private func scrollToCentre(_ field: NSView) {
        guard let clip = enclosingScrollView?.contentView else { return }
        layoutSubtreeIfNeeded()
        let highest = Swift.max(frame.height - clip.bounds.height, 0)
        let y = Swift.min(Swift.max(field.frame.midY - clip.bounds.height / 2, 0), highest)
        guard window != nil else { return clip.setBoundsOrigin(NSPoint(x: 0, y: y)) }
        clip.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }
}

/// A button that looks like a text field and shows what works an input.
@MainActor
final class ControlFieldButton: NSButton {
    let input: ConsoleInput
    var makeMenu: (() -> NSMenu?)?

    var assignment = ControlsListView.Assignment() {
        didSet {
            guard assignment != oldValue else { return }
            toolTip = assignment.text.isEmpty ? nil : assignment.text
            needsDisplay = true
        }
    }

    var isChosen = false {
        didSet { needsDisplay = true }
    }

    init(input: ConsoleInput) {
        self.input = input
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        setAccessibilityHelp(String(localized: "To assign a new button to \(input.label), press this button, then press the button on your gamepad."))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset: CGFloat = isChosen ? 1 : 0.5
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: 4, yRadius: 4)
        NSColor.textBackgroundColor.setFill()
        box.fill()
        (isChosen ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
        box.lineWidth = isChosen ? 2 : 1
        box.stroke()

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: assignment.text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: assignment.isChanged ? .bold : .regular),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
        let height = text.size().height
        text.draw(in: NSRect(x: 6, y: (bounds.height - height) / 2, width: bounds.width - 12, height: height))
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }

    override func accessibilityLabel() -> String? {
        "\(input.label): \(assignment.text.isEmpty ? String(localized: "Not assigned") : assignment.text)"
    }
}
