import AppKit

/// A container that accepts files and folders dragged from the Finder.
/// It only shows the drop highlight and hands the URLs on; what a drop
/// means is the owner's decision (`canAccept`, `onDrop`).
final class FileDropView: NSView {
    /// Whether the dragged URLs are worth offering a drop for.
    var canAccept: ([URL]) -> Bool = { _ in false }
    /// Performs the drop; returns whether anything was taken.
    var onDrop: ([URL]) -> Bool = { _ in false }

    private var isHighlighted = false {
        didSet {
            guard isHighlighted != oldValue else { return }
            layer?.borderWidth = isHighlighted ? 3 : 0
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let accepted = canAccept(urls(in: sender))
        isHighlighted = accepted
        return accepted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isHighlighted = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isHighlighted = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isHighlighted = false
        return onDrop(urls(in: sender))
    }

    private func urls(in info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }
}
