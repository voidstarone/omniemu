import AppKit

/// Cell root view. NSCollectionViewItem itself is not a responder, and the
/// artwork/label subviews swallow mouseDown, so double clicks are detected
/// with a gesture recognizer instead: recognizers receive events for the
/// whole view subtree regardless of which subview is hit.
@MainActor
private final class GameCellRootView: NSView {}

/// Poster-style grid cell: box art at its own shape, the title floating
/// below it and an optional console/year line under that. Loads artwork
/// asynchronously with reuse protection.
@MainActor
final class GameCellView: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GameCell")

    private let posterView = GamePosterView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private var posterHeight: NSLayoutConstraint?
    private var titleTop: NSLayoutConstraint?
    private var subtitleTop: NSLayoutConstraint?
    private var loadGeneration = 0
    private var gameID: String?
    private var artworkLoadTask: Task<Void, Never>?
    /// Finds the artwork of the game shown; nil while there is none.
    private var findArtwork: (@MainActor () async -> NSImage?)?
    /// Fired on every click, the first of a double click included.
    var onClick: (() -> Void)?
    /// Fired on double click.
    var onDoubleClick: (() -> Void)?

    override func loadView() {
        let root = makeRootView()
        view = root

        posterView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(posterView)
        makeLabels(in: root)
        activateConstraints(in: root)
    }

    private func makeRootView() -> NSView {
        // The collection view adds the root with autoresizing-mask
        // constraints at its initial frame before sizing it; a zero frame
        // would conflict with the label insets on that first pass.
        let initialSize = GameTileStyle.desktop.itemSize(captions: GameTileCaptions())
        let root = GameCellRootView(frame: NSRect(origin: .zero, size: initialSize))
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked(_:)))
        doubleClick.numberOfClicksRequired = 2
        doubleClick.delaysPrimaryMouseButtonEvents = false
        root.addGestureRecognizer(doubleClick)
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:)))
        click.delaysPrimaryMouseButtonEvents = false
        root.addGestureRecognizer(click)
        // One VoiceOver element per tile: the title, with the scan state
        // as its value while the game has work outstanding.
        root.setAccessibilityElement(true)
        root.setAccessibilityRole(.group)
        return root
    }

    private func makeLabels(in root: NSView) {
        for label in [titleLabel, subtitleLabel] {
            label.alignment = .center
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            root.addSubview(label)
        }
    }

    /// Every subview must already be in `root`: the constraints relate
    /// them to each other and to the root.
    private func activateConstraints(in root: NSView) {
        let posterHeight = posterHeightConstraint(for: .desktop)
        let titleTop = titleLabel.topAnchor.constraint(equalTo: posterView.bottomAnchor, constant: GameTileStyle.desktop.captionGap)
        let subtitleTop = subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: GameTileStyle.desktop.lineGap)
        self.posterHeight = posterHeight
        self.titleTop = titleTop
        self.subtitleTop = subtitleTop
        // Label insets give way rather than conflict if the root is ever
        // narrower than them.
        let labelInsets = [
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),
            subtitleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),
        ]
        for inset in labelInsets {
            inset.priority = .init(999)
        }
        NSLayoutConstraint.activate(labelInsets + [
            posterView.topAnchor.constraint(equalTo: root.topAnchor),
            posterView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            posterView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            posterHeight,

            titleTop,
            subtitleTop,
        ])
    }

    func configure(
        game: GameDefinition,
        loader: ArtworkImageLoader,
        style: GameTileStyle,
        captions: GameTileCaptions,
        workState: GameWorkState? = nil,
        showsArtwork: Bool = true,
        reducesMotion: Bool
    ) {
        // Clear the old artwork here rather than relying on AppKit to call
        // prepareForReuse first.
        dropArtwork()
        gameID = game.id
        apply(style)

        titleLabel.stringValue = game.displayTitle
        let subtitle = captions.subtitle(console: game.consoleTitle, year: game.year)
        subtitleLabel.stringValue = subtitle ?? ""
        subtitleLabel.isHidden = subtitle == nil
        posterView.showsFavorite = game.isFavorite
        // Games on a disconnected volume stay listed but greyed out.
        let dimmed = !game.available
        titleLabel.textColor = dimmed ? .tertiaryLabelColor : .labelColor
        subtitleLabel.textColor = dimmed ? .quaternaryLabelColor : .secondaryLabelColor
        posterView.alphaValue = dimmed ? 0.35 : 1
        // A reused cell shows the new game's state at once, not a fade.
        view.setAccessibilityLabel(game.displayTitle)
        setWorkState(workState, animated: false, reducesMotion: reducesMotion)

        findArtwork = { await loader.image(for: game) }
        if showsArtwork { loadArtwork() }
    }

    /// Shows the game without its artwork until `loadArtwork()`.
    func dropArtwork() {
        loadGeneration += 1
        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        posterView.image = nil
    }

    func loadArtwork() {
        guard let findArtwork else { return }
        loadGeneration += 1
        let generation = loadGeneration
        artworkLoadTask?.cancel()
        artworkLoadTask = Task { [weak self] in
            let image = await findArtwork()
            guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
            self.posterView.image = image
        }
    }

    /// Shows the game's library-scan state over its artwork and tells
    /// VoiceOver about it.
    func setWorkState(_ state: GameWorkState?, animated: Bool, reducesMotion: Bool) {
        posterView.setWorkState(state, animated: animated, reducesMotion: reducesMotion)
        view.setAccessibilityValue(LibraryScanProgressText.accessibilityValue(for: state))
    }

    private func apply(_ style: GameTileStyle) {
        let height = posterHeightConstraint(for: style)
        if height.multiplier != posterHeight?.multiplier {
            posterHeight?.isActive = false
            height.isActive = true
            posterHeight = height
        }
        titleTop?.constant = style.captionGap
        subtitleTop?.constant = style.lineGap
        titleLabel.font = style.titleFont
        subtitleLabel.font = style.subtitleFont
        posterView.cornerRadius = style.cornerRadius
        posterView.badgeFontSize = style.titleFontSize + 1
        posterView.usesLargeOverlay = style.artHeight > GameTileStyle.desktop.artHeight
    }

    /// The artwork box follows the tile's width, so tiles already on screen
    /// resize with the grid without being configured again.
    private func posterHeightConstraint(for style: GameTileStyle) -> NSLayoutConstraint {
        posterView.heightAnchor.constraint(equalTo: posterView.widthAnchor, multiplier: style.artHeight / style.width)
    }

    /// The artwork as shown, and where it is in `view`'s coordinates.
    var artwork: NSImage? { posterView.image }
    func artworkFrame(in view: NSView) -> NSRect {
        posterView.convert(posterView.artworkFrame, to: view)
    }

    @objc private func clicked(_ sender: NSClickGestureRecognizer) {
        onClick?()
    }

    @objc private func doubleClicked(_ sender: NSClickGestureRecognizer) {
        NSLog("OmniEmu cell doubleClicked: %@", gameID ?? "nil")
        onDoubleClick?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        dropArtwork()
        findArtwork = nil
        gameID = nil
        posterView.showsFavorite = false
        setWorkState(nil, animated: false, reducesMotion: true)
    }

    override var isSelected: Bool {
        didSet { posterView.isSelected = isSelected }
    }
}
