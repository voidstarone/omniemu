import AppKit
import SwiftUI

/// Hosts the Home view in the library window and gives it the keyboard.
@MainActor
final class HomeViewController: NSViewController {
    /// Takes the keys SwiftUI has no use for.
    private final class KeyView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    let model: HomeModel
    private let history: PlayHistoryReading
    private var historyToken: UUID?

    init(model: HomeModel, history: PlayHistoryReading) {
        self.model = model
        self.history = history
        super.init(nibName: nil, bundle: nil)
        historyToken = history.addObserver { [weak model] in model?.historyChanged() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let root = KeyView()
        let hosting = NSHostingView(rootView: HomeView(model: model))
        // The window decides the size, not the shelves.
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: root.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        view = root
    }

    /// Call from the owner; `deinit` must not hop onto the main actor.
    func tearDown() {
        historyToken.map(history.removeObserver)
        historyToken = nil
    }

    func dropPictures() {
        model.dropPictures()
        // SwiftUI may put off updates of a window nobody sees, and holds on
        // to the old pictures until then.
        if isViewLoaded { view.layoutSubtreeIfNeeded() }
    }

    func restorePictures() { model.restorePictures() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Escape
            if !model.goBack() { super.keyDown(with: event) }
        case 123 where model.page?.openScreen != nil: // Left
            model.stepScreen(by: -1)
        case 124 where model.page?.openScreen != nil: // Right
            model.stepScreen(by: 1)
        case 36, 76: // Return, Enter
            withOpenGame(event) { model.actions?.play($0) }
        case 3: // F
            withOpenGame(event) { model.actions?.toggleFavorite(of: $0) }
        default:
            super.keyDown(with: event)
        }
    }

    private func withOpenGame(_ event: NSEvent, _ action: (GameDefinition) -> Void) {
        guard let game = model.openGame else { return super.keyDown(with: event) }
        action(game)
    }
}
