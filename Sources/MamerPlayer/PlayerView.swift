import AppKit

/// The game with its control bar, which comes up when the mouse moves and
/// leaves with it. A light gun moves the pointer all the time, so in gun
/// games the Tab key alone shows and hides the bar.
@MainActor
final class PlayerView: NSView {
    private static let idleTime = Duration.seconds(2.5)

    private let game: GameView
    private let bar: ControlBar
    private let followsMouse: Bool
    private var hiding: Task<Void, Never>?

    init(game: GameView, bar: ControlBar, followsMouse: Bool) {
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
        if followsMouse {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseMoved(with event: NSEvent) {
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
    }

    private func hideBar() {
        hiding?.cancel()
        bar.isHidden = true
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
