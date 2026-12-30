import AppKit
import PlayerControl

/// Asks before a game goes back to a state, which loses what was played since.
@MainActor
protocol StateLoadPrompting {
    func ask(toLoad save: GameSave, in window: NSWindow, answer: @escaping @MainActor (_ isWanted: Bool) -> Void)
}

@MainActor
struct StateLoadPromptImpl: StateLoadPrompting {
    private static let pictureSize = NSSize(width: 320, height: 240)

    let pictures: StatePictureLoading

    func ask(toLoad save: GameSave, in window: NSWindow, answer: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Load this state?")
        alert.informativeText = save.title + "\n" + String(localized: "Goes back to the state you saved. Anything since then is lost.")
        alert.addButton(withTitle: String(localized: "Load"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard save.picture != nil else { return show(alert, in: window, answer: answer) }
        // Its room is there from the start, so the question does not move
        // under the pointer.
        let view = NSImageView(frame: NSRect(origin: .zero, size: Self.pictureSize))
        view.imageScaling = .scaleProportionallyUpOrDown
        alert.accessoryView = view
        Task { [pictures] in
            if let picture = await pictures.picture(of: save) { view.image = NSImage(cgImage: picture, size: .zero) }
        }
        show(alert, in: window, answer: answer)
    }

    private func show(_ alert: NSAlert, in window: NSWindow, answer: @escaping @MainActor (Bool) -> Void) {
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { answer(response == .alertFirstButtonReturn) }
        }
    }
}
