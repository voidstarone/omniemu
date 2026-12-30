import AppKit

/// A line of text that opens a page, as a link on a web page does.
@MainActor
final class LinkButton: NSButton {
    private let link: URL
    private let links: LinkOpening

    init(title: String, link: URL, links: LinkOpening) {
        self.link = link
        self.links = links
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        font = .systemFont(ofSize: 11)
        contentTintColor = .linkColor
        toolTip = link.absoluteString
        setAccessibilityRole(.link)
        target = self
        action = #selector(openLink)
        translatesAutoresizingMaskIntoConstraints = false
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Where users can give something back.
    static func donation(links: LinkOpening) -> LinkButton {
        LinkButton(title: String(localized: "Buy Me a Coffee"), link: DonationPage.url, links: links)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    @objc private func openLink() { links.open(link) }
}
