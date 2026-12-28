import AppKit

/// Sheet that shows every image the sources have for one game and lets
/// the user pick the one to use. Images appear as the search finds them.
@MainActor
final class ArtworkChooserController: NSViewController {
    private let gameTitle: String
    private let options: AsyncStream<ArtworkOption>
    private let onChoose: (ArtworkOption) -> Void
    private var found: [ArtworkOption] = []
    private var search: Task<Void, Never>?

    private let rows = NSStackView()
    private let statusLabel = NSTextField(labelWithString: String(localized: "Searching the sources…"))

    private static let columns = 4
    private static let thumbnailSize = NSSize(width: 150, height: 150)

    init(gameTitle: String, options: AsyncStream<ArtworkOption>, onChoose: @escaping (ArtworkOption) -> Void) {
        self.gameTitle = gameTitle
        self.options = options
        self.onChoose = onChoose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let title = NSTextField(labelWithString: String(localized: "Choose an image for \(gameTitle)"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail

        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 12
        rows.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let footer = NSStackView(views: [statusLabel, NSView(), cancel])
        footer.orientation = .horizontal

        let stack = NSStackView(views: [title, scroll, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 480))
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: root.topAnchor),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: 720),
            root.heightAnchor.constraint(equalToConstant: 480),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
            rows.topAnchor.constraint(equalTo: document.topAnchor, constant: 10),
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 10),
            rows.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -10),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -10),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        view = root
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard search == nil else { return }
        let options = options
        search = Task { [weak self] in
            for await option in options {
                self?.add(option)
            }
            self?.searchFinished()
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        search?.cancel()
    }

    private func add(_ option: ArtworkOption) {
        guard let image = NSImage(data: option.data) else { return }
        let index = found.count
        found.append(option)

        let button = NSButton(image: image, target: self, action: #selector(choose(_:)))
        button.tag = index
        button.isBordered = false
        button.imageScaling = .scaleProportionallyUpOrDown
        button.widthAnchor.constraint(equalToConstant: Self.thumbnailSize.width).isActive = true
        button.heightAnchor.constraint(equalToConstant: Self.thumbnailSize.height).isActive = true
        let caption = NSTextField(wrappingLabelWithString: option.caption)
        caption.font = .systemFont(ofSize: 10)
        caption.textColor = .secondaryLabelColor
        caption.alignment = .center
        caption.preferredMaxLayoutWidth = Self.thumbnailSize.width
        let tile = NSStackView(views: [button, caption])
        tile.orientation = .vertical
        tile.spacing = 4

        if index % Self.columns == 0 {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 14
            rows.addArrangedSubview(row)
        }
        (rows.arrangedSubviews.last as? NSStackView)?.addArrangedSubview(tile)
        statusLabel.stringValue = String(localized: "Searching the sources… \(found.count) found")
    }

    private func searchFinished() {
        statusLabel.stringValue = found.isEmpty
            ? String(localized: "No source has an image for this game.")
            : String(localized: "\(found.count) images found. Click one to use it.")
    }

    @objc private func choose(_ sender: NSButton) {
        guard found.indices.contains(sender.tag) else { return }
        onChoose(found[sender.tag])
        close()
    }

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    /// Ends the sheet and the search behind it.
    private func close() {
        search?.cancel()
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}

/// Top-left origin, so the image rows start at the top of the scroll view.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
