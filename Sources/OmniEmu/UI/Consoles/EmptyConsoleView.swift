import AppKit

/// Stands where a console's games would be while it has none: a place to
/// drag games to, and the steps to playing them, with the core to install
/// and a place for the BIOS.
@MainActor
final class EmptyConsoleView: NSView {
    /// What there are no games of.
    enum Subject: Equatable {
        case library
        case console(ConsoleCatalog.Console)

        var console: ConsoleCatalog.Console? {
            if case .console(let console) = self { console } else { nil }
        }
    }

    /// Takes games dropped on the box.
    var onDropGames: (([URL]) -> Bool)?

    let gamesWell = FileDropView()
    let playerGuide = PlatformPlayerGuideView()
    let settingsButton = NSButton()
    private(set) var subject: Subject?

    private let setup: ConsolePlayerSetup
    private let icons: ConsoleIconLoading
    private let picture = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let explanation = NSTextField(wrappingLabelWithString: "")
    private let noPlayer = NSTextField(wrappingLabelWithString: "")
    private var loading: Task<Void, Never>?

    init(setup: ConsolePlayerSetup, icons: ConsoleIconLoading) {
        self.setup = setup
        self.icons = icons
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layOut()
        playerGuide.onAction = { [weak self] action in
            guard let self, let console = subject?.console else { return }
            self.setup.perform(action, for: console)
            refresh()
        }
        playerGuide.onDrop = { [weak self] files in
            guard let self, let console = subject?.console else { return }
            self.setup.addBIOS(files, for: console)
        }
        setup.observe { [weak self] in self?.refresh() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Nil when there are games to see instead.
    func show(_ subject: Subject?) {
        guard subject != self.subject else { return refresh() }
        self.subject = subject
        isHidden = subject == nil
        playerGuide.show(nil)
        showNoPlayer(for: nil)
        guard let subject else { return }
        picture.image = NSImage(systemSymbolName: "gamecontroller", accessibilityDescription: nil)
        switch subject {
        case .library:
            title.stringValue = String(localized: "Drag & Drop Games Here")
            explanation.stringValue = String(localized: "Your games appear here once you have added some.")
        case .console(let console):
            title.stringValue = String(localized: "Drag & Drop \(console.title) Games Here")
            explanation.stringValue = String(localized: "Your \(console.title) games appear here once you have added some.")
        }
        gamesWell.setAccessibilityLabel(title.stringValue)
        refresh()
    }

    /// Looks again at what is installed.
    func refresh() {
        loading?.cancel()
        guard let console = subject?.console else { return }
        loading = Task { [weak self, setup, icons] in
            let icon = await icons.icon(for: console.key)
            let guide = await setup.guide(for: console)
            guard !Task.isCancelled, let self else { return }
            if let icon { picture.image = icon }
            playerGuide.show(guide)
            showNoPlayer(for: guide == nil ? console : nil)
        }
    }

    /// Returns once the last `show` or `refresh` is on screen.
    func finishLoading() async { await loading?.value }

    private func showNoPlayer(for console: ConsoleCatalog.Console?) {
        noPlayer.isHidden = console == nil
        settingsButton.isHidden = console == nil
        noPlayer.stringValue = console.map { String(localized: "\($0.title) games need an emulator of their own: there is no built-in core for them.") } ?? ""
    }

    @objc private func openSettings(_ sender: NSButton) {
        subject?.console.map(setup.showEmulators)
    }

    // MARK: - Layout

    private static let width: CGFloat = 520

    private func layOut() {
        layOutWell()
        noPlayer.alignment = .center
        noPlayer.textColor = .secondaryLabelColor
        noPlayer.isSelectable = false
        PrefsLayout.configureButton(settingsButton, title: String(localized: "Choose an Emulator…"), target: self, action: #selector(openSettings(_:)))

        let column = NSStackView()
        column.orientation = .vertical
        column.alignment = .centerX
        column.spacing = 24
        column.translatesAutoresizingMaskIntoConstraints = false
        for view in [gamesWell, playerGuide, noPlayer] { PrefsLayout.addFullWidth(view, to: column) }
        column.addArrangedSubview(settingsButton)

        let content = NSView()
        content.addSubview(column)
        let preferredWidth = column.widthAnchor.constraint(equalToConstant: Self.width)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: content.topAnchor, constant: 40),
            column.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -40),
            column.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            column.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 24),
            preferredWidth,
        ])
        let scroll = VerticalScrollContainer(content: content)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func layOutWell() {
        gamesWell.cornerRadius = DashedBorderView.cornerRadius
        gamesWell.canAccept = { !$0.isEmpty }
        gamesWell.onDrop = { [weak self] in self?.onDropGames?($0) ?? false }
        gamesWell.setAccessibilityElement(true)
        gamesWell.setAccessibilityRole(.group)

        let border = DashedBorderView()
        border.translatesAutoresizingMaskIntoConstraints = false
        gamesWell.addSubview(border)
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.contentTintColor = .tertiaryLabelColor
        picture.unregisterDraggedTypes()
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        explanation.font = .systemFont(ofSize: 13)
        explanation.textColor = .secondaryLabelColor
        for label in [title, explanation] {
            label.alignment = .center
            label.isSelectable = false
        }
        for view in [picture, title, explanation] {
            view.translatesAutoresizingMaskIntoConstraints = false
            gamesWell.addSubview(view)
        }
        NSLayoutConstraint.activate([
            border.topAnchor.constraint(equalTo: gamesWell.topAnchor),
            border.leadingAnchor.constraint(equalTo: gamesWell.leadingAnchor),
            border.trailingAnchor.constraint(equalTo: gamesWell.trailingAnchor),
            border.bottomAnchor.constraint(equalTo: gamesWell.bottomAnchor),
            picture.topAnchor.constraint(equalTo: gamesWell.topAnchor, constant: 20),
            picture.centerXAnchor.constraint(equalTo: gamesWell.centerXAnchor),
            picture.widthAnchor.constraint(equalToConstant: 128),
            picture.heightAnchor.constraint(equalToConstant: 128),
            title.topAnchor.constraint(equalTo: picture.bottomAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: gamesWell.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(equalTo: gamesWell.trailingAnchor, constant: -20),
            explanation.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            explanation.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            explanation.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            explanation.bottomAnchor.constraint(equalTo: gamesWell.bottomAnchor, constant: -24),
        ])
    }
}

/// The outline of a place to drop files on.
@MainActor
private final class DashedBorderView: NSView {
    static let cornerRadius: CGFloat = 14

    /// Drawn, so that the colour follows the appearance.
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSColor.tertiaryLabelColor.setStroke()
        path.lineWidth = 2
        path.setLineDash([9, 6], count: 2, phase: 0)
        path.stroke()
    }
}
