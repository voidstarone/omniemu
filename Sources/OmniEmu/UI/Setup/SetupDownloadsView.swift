import AppKit

/// The spinner in the corner of the setup assistant while something is on
/// its way.
@MainActor
final class SetupDownloadsView: NSStackView {
    private let label = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        spinner.style = .spinning
        spinner.controlSize = .small
        label.textColor = .secondaryLabelColor
        setViews([label, spinner], in: .trailing)
        spacing = 8
        translatesAutoresizingMaskIntoConstraints = false
        show([])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func show(_ names: [String]) {
        isHidden = names.isEmpty
        label.stringValue = Self.text(for: names)
        if names.isEmpty { spinner.stopAnimation(nil) } else { spinner.startAnimation(nil) }
    }

    static func text(for names: [String]) -> String {
        names.count > 2 ? String(localized: "Downloading \(names.count) items…") : String(localized: "Downloading \(names.formatted(.list(type: .and)))…")
    }
}
