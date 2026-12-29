import AppKit

/// Covers a tile's artwork while its game waits for or goes through
/// metadata work: dimmed with a clock while queued, a spinner while being
/// worked on. Hidden when the game is ready. VoiceOver hears the state
/// through the tile itself, so the overlay is not an element of its own.
@MainActor
final class GameTileWorkOverlayView: NSView {
    private let stack = NSStackView()
    private let symbol = NSImageView()
    private let spinner = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "")
    private(set) var state: GameWorkState?

    /// Larger spinner and text for the cabinet's tiles.
    var isLarge = false {
        didSet {
            guard isLarge != oldValue else { return }
            applySize()
        }
    }

    var cornerRadius: CGFloat = 5 {
        didSet { layer?.cornerRadius = cornerRadius }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // It dims the artwork, so the spinner must be a light one.
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        isHidden = true
        setAccessibilityElement(false)

        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        symbol.contentTintColor = NSColor(calibratedWhite: 1, alpha: 0.85)
        label.textColor = NSColor(calibratedWhite: 1, alpha: 0.9)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = .zero
        label.shadow = shadow

        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [symbol, spinner, label] as [NSView] {
            stack.addArrangedSubview(view)
        }
        addSubview(stack)
        // The overlay is laid out by frame and starts at zero size, so the
        // insets give way rather than fight that width before the first layout.
        let leadingInset = stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4)
        let trailingInset = stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        leadingInset.priority = .defaultHigh
        trailingInset.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingInset,
            trailingInset,
        ])
        applySize()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Shows `state`; nil hides the overlay. Fades unless `animated` is
    /// off or the user asked for reduced motion.
    func setState(_ state: GameWorkState?, animated: Bool, reducesMotion: Bool) {
        guard state != self.state else { return }
        let wasShown = self.state != nil
        self.state = state
        if let state { show(state, reducesMotion: reducesMotion) }
        guard animated, !reducesMotion, window != nil, wasShown != (state != nil) else {
            alphaValue = 1
            isHidden = state == nil
            if state == nil { spinner.stopAnimation(nil) }
            return
        }
        isHidden = false
        alphaValue = wasShown ? 1 : 0
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            animator().alphaValue = state == nil ? 0 : 1
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.state == nil else { return }
                self.isHidden = true
                self.spinner.stopAnimation(nil)
            }
        })
    }

    private func show(_ state: GameWorkState, reducesMotion: Bool) {
        label.stringValue = LibraryScanProgressText.overlay(for: state)
        // Under reduced motion the spinner gives way to a still symbol.
        let spins = state == .processing && !reducesMotion
        let symbolName = state == .queued ? "clock" : "arrow.down.circle"
        symbol.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        symbol.isHidden = spins
        spinner.isHidden = !spins
        if spins {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        layer?.backgroundColor = NSColor.black.withAlphaComponent(state == .queued ? 0.55 : 0.4).cgColor
    }

    private func applySize() {
        spinner.controlSize = isLarge ? .regular : .small
        let pointSize: CGFloat = isLarge ? 26 : 18
        symbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        label.font = .systemFont(ofSize: isLarge ? 15 : 11, weight: .semibold)
    }
}
