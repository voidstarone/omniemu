import AppKit

/// Hosts a view in a vertical scroll view: the view fills the visible
/// area when it fits and scrolls when it is taller, so content never
/// forces its window past the screen. The hosted view lays itself out with
/// constraints; its own minimum height decides when scrolling starts.
@MainActor
final class VerticalScrollContainer: NSView {
    init(content: NSView) {
        super.init(frame: content.frame)
        autoresizingMask = [.width, .height]

        let document = TopAlignedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = document
        addSubview(scroll)

        let clip = scroll.contentView
        // Fill the visible height when the content is shorter; grow past
        // it (and scroll) when the content needs more.
        let fill = document.heightAnchor.constraint(equalTo: clip.heightAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            document.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor),
            fill,

            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Flipped, so the content starts at the top rather than the bottom.
    private final class TopAlignedView: NSView {
        override var isFlipped: Bool { true }
    }
}
