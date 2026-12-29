import AppKit

/// Remembers that the user was told there is no game folder left.
protocol NoGameFoldersMemory: AnyObject {
    var wasTold: Bool { get set }
}

/// App state, not a setting, so it stays out of the user's config file.
final class NoGameFoldersMemoryImpl: NoGameFoldersMemory {
    static let key = "NoGameFoldersNoticeShown"

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    var wasTold: Bool {
        get { defaults.bool(forKey: Self.key) }
        set { defaults.set(newValue, forKey: Self.key) }
    }
}

@MainActor
protocol NoGameFoldersPrompting {
    /// Returns whether the user wants to choose folders now.
    func offerFolders(defaultLocation: String) -> Bool
}

/// Tells the user, once, that no console has a game folder and what then
/// happens to games dragged in.
@MainActor
final class NoGameFoldersNotice {
    private let memory: NoGameFoldersMemory
    private let prompt: NoGameFoldersPrompting

    init(memory: NoGameFoldersMemory, prompt: NoGameFoldersPrompting) {
        self.memory = memory
        self.prompt = prompt
    }

    func show(for config: AppConfig, chooseFolders: () -> Void) {
        guard config.setupCompleted, config.hasNoGameFolders, !memory.wasTold else { return }
        memory.wasTold = true
        if prompt.offerFolders(defaultLocation: config.storage.root.path) { chooseFolders() }
    }
}

struct NoGameFoldersPromptImpl: NoGameFoldersPrompting {
    func offerFolders(defaultLocation: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "No console has a game folder")
        alert.informativeText = String(localized: "When you drag in a game, OmniEmu will use the default folder of its console, in:\n\(defaultLocation)\n\nYou can also choose folders in Preferences > Platforms.")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Choose Folders…"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}
