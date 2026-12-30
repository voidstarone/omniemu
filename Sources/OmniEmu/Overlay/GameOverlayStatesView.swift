import AppKit
import PlayerControl

/// The overlay's page of save states: a list with small pictures, and the
/// selected one's picture large beside it.
@MainActor
final class GameOverlayStatesView: NSView {
    var onChoose: ((GameOverlayMenu.Item) -> Void)?

    private let pictures: StatePictureLoading
    private let preview = NSImageView()
    private let noPicture = NSTextField(labelWithString: String(localized: "No Picture"))
    private let detail = NSTextField(labelWithString: "")
    private var rows: [GameOverlayStateRow] = []
    private var firstVisible = 0
    private var selected: Int?
    private var scrolled: CGFloat = 0
    /// By place in the list; one that is missing is not asked for again.
    private var asked: Set<Int> = []

    init(pictures: StatePictureLoading) {
        self.pictures = pictures
        super.init(frame: .zero)
        preview.imageScaling = .scaleProportionallyUpOrDown
        for label in [noPicture, detail] {
            label.textColor = .secondaryLabelColor
            label.alignment = .center
        }
        detail.lineBreakMode = .byWordWrapping
        detail.maximumNumberOfLines = 3
        detail.cell?.truncatesLastVisibleLine = true
        [preview, noPicture, detail].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func update(_ menu: GameOverlayMenu, emulator: String) {
        if rows.map(\.item) != menu.items { rebuild(menu.items) }
        for row in rows {
            row.title = GameOverlayText.title(for: row.item, in: menu, emulator: emulator)
            row.isHighlightedItem = row.item == menu.selection
        }
        detail.stringValue = GameOverlayText.detail(for: menu, emulator: emulator)
        let selection = menu.items.firstIndex(of: menu.selection)
        if selection != selected {
            selected = selection
            showSelection()
        }
        arrange()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize != frame.size
        super.setFrameSize(newSize)
        guard isNew else { return }
        showSelection()
        arrange()
    }

    override func scrollWheel(with event: NSEvent) {
        scrolled -= event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? sizes.rowHeight : 1)
        let steps = Int(scrolled)
        guard steps != 0 else { return }
        scrolled -= CGFloat(steps)
        firstVisible += steps
        arrange()
    }

    // MARK: - Layout

    /// Follow the room there is, as the menu's do.
    private struct Sizes {
        let scale: CGFloat
        let list: CGFloat
        let visibleRows: Int

        init(_ size: NSSize) {
            scale = min(size.width / 1100, size.height / 640, 1)
            list = (size.width * 0.4).rounded()
            visibleRows = max(Int((size.height + max(8 * scale, 4)) / (max(76 * scale, 46) + max(8 * scale, 4))), 1)
        }

        var rowHeight: CGFloat { max(76 * scale, 46) }
        var gap: CGFloat { max(8 * scale, 4) }
        var columnGap: CGFloat { max(40 * scale, 16) }
        var rowFont: CGFloat { max(17 * scale, 12) }
        var detailFont: CGFloat { max(15 * scale, 11) }
        var detailHeight: CGFloat { detailFont * 4 }
    }

    private var sizes: Sizes { Sizes(bounds.size) }

    private func rebuild(_ items: [GameOverlayMenu.Item]) {
        rows.forEach { $0.removeFromSuperview() }
        rows = items.map { GameOverlayStateRow(item: $0) }
        for row in rows {
            row.target = self
            row.action = #selector(rowClicked(_:))
            addSubview(row)
        }
        asked = []
        selected = nil
        firstVisible = 0
    }

    /// Moves the list no further than the selected row needs.
    private func showSelection() {
        guard let selected else { return }
        firstVisible = min(max(firstVisible, selected - sizes.visibleRows + 1), selected)
    }

    private func arrange() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let sizes = sizes
        firstVisible = max(min(firstVisible, rows.count - sizes.visibleRows), 0)
        let shown = min(rows.count, sizes.visibleRows)
        let height = CGFloat(shown) * (sizes.rowHeight + sizes.gap) - sizes.gap
        let top = (bounds.height + height) / 2
        for (index, row) in rows.enumerated() {
            let place = index - firstVisible
            row.isHidden = place < 0 || place >= sizes.visibleRows
            guard !row.isHidden else { continue }
            row.fontSize = sizes.rowFont
            row.frame = NSRect(
                x: 0, y: top - CGFloat(place) * (sizes.rowHeight + sizes.gap) - sizes.rowHeight,
                width: sizes.list, height: sizes.rowHeight
            )
            loadPicture(at: index)
        }
        if let selected { loadPicture(at: selected) }
        arrangePreview(sizes)
    }

    private func arrangePreview(_ sizes: Sizes) {
        let left = sizes.list + sizes.columnGap, width = max(bounds.width - left, 0)
        let height = max(min(width * 3 / 4, bounds.height - sizes.detailHeight - sizes.gap), 0)
        let bottom = (bounds.height - height - sizes.gap - sizes.detailHeight) / 2
        detail.font = .systemFont(ofSize: sizes.detailFont)
        detail.frame = NSRect(x: left, y: bottom, width: width, height: sizes.detailHeight)
        preview.frame = NSRect(x: left, y: bottom + sizes.detailHeight + sizes.gap, width: width, height: height)
        noPicture.font = .systemFont(ofSize: sizes.detailFont)
        let label = noPicture.fittingSize
        noPicture.frame = NSRect(x: left, y: preview.frame.midY - label.height / 2, width: width, height: label.height)
        showPreview()
    }

    // MARK: - Pictures

    private func loadPicture(at index: Int) {
        guard case .action(.load(let save)) = rows[index].item, asked.insert(index).inserted else { return }
        let row = rows[index]
        Task { [weak self, weak row, pictures] in
            let picture = await pictures.picture(of: save)
            row?.show(picture.map { NSImage(cgImage: $0, size: .zero) })
            self?.showPreview()
        }
    }

    private func showPreview() {
        let row = selected.flatMap { rows.indices.contains($0) ? rows[$0] : nil }
        preview.image = row?.picture
        noPicture.isHidden = row?.lacksPicture != true
    }

    @objc private func rowClicked(_ sender: GameOverlayStateRow) { onChoose?(sender.item) }
}

/// One state in the list, or the way back.
@MainActor
final class GameOverlayStateRow: NSButton {
    let item: GameOverlayMenu.Item
    private(set) var picture: NSImage?
    /// Looked for and not there.
    private(set) var lacksPicture = false
    var fontSize: CGFloat = 12 {
        didSet { needsDisplay = true }
    }
    var isHighlightedItem = false {
        didSet { needsDisplay = true }
    }
    override var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }

    init(item: GameOverlayMenu.Item) {
        self.item = item
        super.init(frame: .zero)
        isBordered = false
        // The panel routes the keyboard itself.
        refusesFirstResponder = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    func show(_ picture: NSImage?) {
        self.picture = picture
        lacksPicture = picture == nil
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        (isHighlightedItem ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.1)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        let inset = (bounds.height * 0.08).rounded()
        var textStart = inset * 3
        if case .action(.load) = item {
            let room = NSRect(x: inset, y: inset, width: (bounds.height - 2 * inset) * 4 / 3, height: bounds.height - 2 * inset)
            draw(picture, in: room)
            textStart = room.maxX + inset * 2
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: isHighlightedItem ? .semibold : .regular),
            .foregroundColor: NSColor.white, .paragraphStyle: style,
        ])
        let room = NSSize(width: max(bounds.width - textStart - inset, 0), height: bounds.height)
        let height = min(text.boundingRect(with: room, options: .usesLineFragmentOrigin).height.rounded(.up), room.height)
        text.draw(
            with: NSRect(x: textStart, y: (bounds.height - height) / 2, width: room.width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        )
    }

    private func draw(_ picture: NSImage?, in room: NSRect) {
        guard let picture, picture.size.width > 0, picture.size.height > 0 else {
            NSColor.black.withAlphaComponent(0.4).setFill()
            room.fill()
            return
        }
        let scale = min(room.width / picture.size.width, room.height / picture.size.height)
        let size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
        // AppKit draws a button's contents from the top down.
        picture.draw(
            in: NSRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
        )
    }
}
