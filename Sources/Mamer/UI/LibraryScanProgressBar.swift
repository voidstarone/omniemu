import AppKit

/// Part of the library's status bar showing the scan and the metadata work
/// after it: a progress bar and a short text. Hidden while there is nothing
/// to show, so the stack view it sits in gives its room away.
@MainActor
final class LibraryScanProgressBar: NSView {
    /// A finished run stays up this long, so the gap between the media
    /// walk ending and the metadata work being queued does not flash the
    /// bar away and back.
    private static let hideDelay: Duration = .milliseconds(600)

    private let indicator = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "")
    private var hideTask: Task<Void, Never>?
    private let accessibility: AccessibilityReading
    private(set) var isShown = false

    init(accessibility: AccessibilityReading) {
        self.accessibility = accessibility
        super.init(frame: .zero)
        alphaValue = 0
        isHidden = true

        indicator.style = .bar
        indicator.controlSize = .small
        indicator.minValue = 0
        indicator.maxValue = 1
        indicator.translatesAutoresizingMaskIntoConstraints = false
        indicator.setAccessibilityLabel(String(localized: "Library scan progress"))
        addSubview(indicator)

        label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        // A long game title gives way before this does.
        label.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            indicator.leadingAnchor.constraint(equalTo: leadingAnchor),
            indicator.widthAnchor.constraint(equalToConstant: 140),
            indicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.topAnchor.constraint(equalTo: topAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows `content`, or hides the bar (after a short grace) when nil.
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
        let alpha: CGFloat = shown ? 1 : 0
        if shown { isHidden = false }
        guard !accessibility.reducesMotion, window != nil else {
            alphaValue = alpha
            hideIfFadedOut()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            animator().alphaValue = alpha
        }, completionHandler: {
            MainActor.assumeIsolated { [weak self] in self?.hideIfFadedOut() }
        })
    }

    private func hideIfFadedOut() {
        guard !isShown else { return }
        isHidden = true
    }
}
