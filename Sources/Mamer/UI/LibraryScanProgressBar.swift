import AppKit

/// Strip at the bottom of the library window showing the scan and the
/// metadata work after it: a progress bar and a short status line. It
/// takes layout room only while there is something to show (its height
/// collapses to zero otherwise), so it never covers the grid.
@MainActor
final class LibraryScanProgressBar: NSView {
    static let shownHeight: CGFloat = 26
    /// A finished run stays up this long, so the gap between the media
    /// walk ending and the metadata work being queued does not flash the
    /// strip away and back.
    private static let hideDelay: Duration = .milliseconds(600)

    private let indicator = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "")
    private lazy var heightConstraint = heightAnchor.constraint(equalToConstant: 0)
    private var hideTask: Task<Void, Never>?
    private(set) var isShown = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 1).cgColor
        alphaValue = 0
        isHidden = true

        indicator.style = .bar
        indicator.controlSize = .small
        indicator.minValue = 0
        indicator.maxValue = 1
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.setAccessibilityLabel("Library scan progress")
        addSubview(indicator)

        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(label)

        // The contents keep their own height while the strip collapses;
        // the layer clips them.
        let centerY = indicator.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.shownHeight / 2)
        NSLayoutConstraint.activate([
            heightConstraint,
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            indicator.widthAnchor.constraint(equalToConstant: 180),
            centerY,
            label.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: 10),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: indicator.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows `content`, or hides the strip (after a short grace) when nil.
    func render(_ content: LibraryScanBarContent?) {
        guard let content else {
            scheduleHide()
            return
        }
        hideTask?.cancel()
        hideTask = nil
        label.stringValue = content.text
        if let fraction = content.fraction {
            indicator.stopAnimation(nil)
            indicator.isIndeterminate = false
            indicator.doubleValue = fraction
        } else if !indicator.isIndeterminate || !isShown {
            indicator.isIndeterminate = true
            indicator.startAnimation(nil)
        }
        setShown(true)
    }

    private func scheduleHide() {
        guard isShown, hideTask == nil else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.hideDelay)
            guard !Task.isCancelled, let self else { return }
            self.hideTask = nil
            self.indicator.stopAnimation(nil)
            self.setShown(false)
        }
    }

    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        let height = shown ? Self.shownHeight : 0
        let alpha: CGFloat = shown ? 1 : 0
        if shown { isHidden = false }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window != nil else {
            heightConstraint.constant = height
            alphaValue = alpha
            hideIfCollapsed()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.allowsImplicitAnimation = true
            heightConstraint.animator().constant = height
            animator().alphaValue = alpha
            superview?.layoutSubtreeIfNeeded()
        }, completionHandler: {
            MainActor.assumeIsolated { [weak self] in self?.hideIfCollapsed() }
        })
    }

    private func hideIfCollapsed() {
        guard !isShown else { return }
        isHidden = true
    }
}
