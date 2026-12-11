import AppKit

/// Cell root view. NSCollectionViewItem itself is not a responder, and the
/// artwork/label subviews swallow mouseDown, so double clicks are detected
/// with a gesture recognizer instead: recognizers receive events for the
/// whole view subtree regardless of which subview is hit.
@MainActor
private final class GameCellRootView: NSView {}

/// Grid cell: box art with title, year, favorite star. Loads artwork
/// asynchronously with reuse protection.
@MainActor
final class GameCellView: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GameCell")

    private let artImageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let yearLabel = NSTextField(labelWithString: "")
    private let starLabel = NSTextField(labelWithString: "★")
    private let gunLabel = NSTextField(labelWithString: "🔫")
    private var loadGeneration = 0
    private var gameID: String?
    private var artworkLoadTask: Task<Void, Never>?
    /// Fired on double click; the library controller launches the game.
    var onDoubleClick: (() -> Void)?

    override func loadView() {
        let root = makeRootView()
        view = root

        makeArtworkView(in: root)
        makeLabels(in: root)
        makeBadges(in: root)
        activateConstraints(in: root)
    }

    private func makeRootView() -> NSView {
        let root = GameCellRootView()
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(doubleClicked(_:)))
        doubleClick.numberOfClicksRequired = 2
        doubleClick.delaysPrimaryMouseButtonEvents = false
        root.addGestureRecognizer(doubleClick)
        root.wantsLayer = true
        root.layer?.cornerRadius = 8
        root.layer?.masksToBounds = true
        root.layer?.backgroundColor = NSColor(calibratedWhite: 0.13, alpha: 1).cgColor
        return root
    }

    private func makeArtworkView(in root: NSView) {
        artImageView.imageScaling = .scaleProportionallyUpOrDown
        artImageView.wantsLayer = true
        artImageView.layer?.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1).cgColor
        artImageView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(artImageView)
    }

    /// Title and year under the artwork.
    private func makeLabels(in root: NSView) {
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(titleLabel)

        yearLabel.font = .systemFont(ofSize: 11, weight: .regular)
        yearLabel.textColor = .secondaryLabelColor
        yearLabel.alignment = .right
        yearLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(yearLabel)
    }

    /// Favorite star and light-gun marker.
    private func makeBadges(in root: NSView) {
        starLabel.font = .systemFont(ofSize: 13, weight: .bold)
        starLabel.textColor = .systemYellow
        starLabel.alignment = .right
        starLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(starLabel)

        gunLabel.font = .systemFont(ofSize: 11)
        gunLabel.alignment = .left
        gunLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(gunLabel)
    }

    /// Every subview must already be in `root`: the constraints relate
    /// them to each other and to the root.
    private func activateConstraints(in root: NSView) {
        NSLayoutConstraint.activate([
            artImageView.topAnchor.constraint(equalTo: root.topAnchor),
            artImageView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            artImageView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            artImageView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -26),

            titleLabel.topAnchor.constraint(equalTo: artImageView.bottomAnchor, constant: 4),
            titleLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: starLabel.leadingAnchor, constant: -4),

            yearLabel.topAnchor.constraint(equalTo: artImageView.bottomAnchor, constant: 6),
            yearLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),
            yearLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 6),

            starLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            starLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -6),

            gunLabel.leadingAnchor.constraint(equalTo: artImageView.leadingAnchor, constant: 4),
            gunLabel.bottomAnchor.constraint(equalTo: artImageView.bottomAnchor, constant: -2),
        ])
    }

    func configure(game: GameDefinition, loader: ArtworkImageLoader) {
        // Bump the generation and clear the old artwork here rather than
        // relying on AppKit to call prepareForReuse first.
        loadGeneration += 1
        let generation = loadGeneration
        artworkLoadTask?.cancel()
        gameID = game.id
        titleLabel.stringValue = game.title
        yearLabel.stringValue = game.year ?? ""
        starLabel.isHidden = !game.isFavorite
        gunLabel.isHidden = !game.isLightGun
        artImageView.image = nil
        // Games on a disconnected volume stay listed but greyed out.
        let dimmed = !game.available
        titleLabel.textColor = dimmed ? .tertiaryLabelColor : .labelColor
        yearLabel.textColor = dimmed ? .tertiaryLabelColor : .secondaryLabelColor
        artImageView.alphaValue = dimmed ? 0.35 : 1

        artworkLoadTask = Task { [weak self] in
            let image = await loader.image(for: game)
            guard !Task.isCancelled, let self, self.loadGeneration == generation else { return }
            self.artImageView.image = image
        }
    }

    @objc private func doubleClicked(_ sender: NSClickGestureRecognizer) {
        NSLog("Mamer cell doubleClicked: %@", gameID ?? "nil")
        onDoubleClick?()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGeneration += 1
        artworkLoadTask?.cancel()
        artworkLoadTask = nil
        gameID = nil
        artImageView.image = nil
        starLabel.isHidden = true
        gunLabel.isHidden = true
    }

    override var isSelected: Bool {
        didSet {
            view.layer?.borderWidth = isSelected ? 3 : 0
            view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }
}
