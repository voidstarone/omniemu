import AppKit

/// The game with its control bar, which comes up when the mouse moves and
/// leaves with it. A light gun moves the pointer all the time, so in gun
/// games the Tab key alone shows and hides the bar.
@MainActor
final class PlayerView: NSView {
    private static let idleTime = Duration.seconds(2.5)

    private let game: HostedGameView
    private let bar: ControlBar
    private let followsMouse: Bool
    private var hiding: Task<Void, Never>?
    private var pointerLock: PointerLocking?
    /// Called when the pointer was pinned or released.
    var onPin: ((_ isPinned: Bool) -> Void)?
    /// The mouse plays, for which the pointer is pinned. It is free while the
    /// controls are shown (Control and Option, Command-B or Tab) or another
    /// window is in front. A click on the game hides the controls.
    var steersWithMouse = false {
        didSet {
            guard steersWithMouse != oldValue else { return }
            if steersWithMouse { hideBar() }
            updatePointerLock()
        }
    }

    init(
        game: HostedGameView, bar: ControlBar, followsMouse: Bool, pointerLock: PointerLocking, notifications: NotificationCenter
    ) {
        self.pointerLock = pointerLock
        self.game = game
        self.bar = bar
        self.followsMouse = followsMouse
        super.init(frame: .zero)
        game.autoresizingMask = [.width, .height]
        addSubview(game)
        bar.isHidden = true
        bar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        NSLayoutConstraint.activate([
            bar.centerXAnchor.constraint(equalTo: centerXAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -36),
        ])
        game.onToggleControls = { [weak self] in self?.toggleControls() }
        game.onReleasePointer = { [weak self] in self?.releasePointer() }
        game.onClickWithoutMouse = { [weak self] in self?.hideBar() }
        if followsMouse {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            notifications.addObserver(self, selector: #selector(windowFocusChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The window closes; the pointer must not stay locked.
    func letPointerGo() {
        hiding?.cancel()
        pointerLock?.unlock()
        pointerLock = nil
    }

    @objc private func windowFocusChanged() { updatePointerLock() }

    private func releasePointer() {
        if steersWithMouse { showBar() }
    }

    private func updatePointerLock() {
        guard let pointerLock else { return }
        let isPinned: Bool
        if steersWithMouse, let window, window.isKeyWindow, bar.isHidden {
            pointerLock.lock(at: window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil)))
            isPinned = true
        } else {
            pointerLock.unlock()
            isPinned = false
        }
        // A free pointer is for the controls and other windows.
        game.passesMouse = isPinned || !steersWithMouse
        onPin?(isPinned)
    }

    override func mouseMoved(with event: NSEvent) {
        guard !steersWithMouse else { return }
        showBar()
        // Kept while the pointer rests on it.
        if !bar.frame.contains(convert(event.locationInWindow, from: nil)) { hideWhenIdle() }
    }

    func toggleControls() {
        if bar.isHidden { showBar() } else { hideBar() }
    }

    private func showBar() {
        hiding?.cancel()
        guard bar.isHidden else { return }
        bar.refresh()
        bar.isHidden = false
        updatePointerLock()
    }

    private func hideBar() {
        hiding?.cancel()
        bar.isHidden = true
        updatePointerLock()
        if followsMouse { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func hideWhenIdle() {
        hiding = Task { [weak self] in
            // Cancelled when the mouse moves again.
            guard (try? await Task.sleep(for: Self.idleTime)) != nil else { return }
            self?.hideBar()
        }
    }
}
