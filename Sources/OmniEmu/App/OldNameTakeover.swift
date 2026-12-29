import AppKit
import FileAccess

/// Takes over what the app kept while it was called Mamer.
protocol OldDataAdopting: Sendable {
    /// Does nothing once everything is moved. After an error the old data is
    /// still in place, and the app must not start: it would begin a new,
    /// empty library that hides the old one for good.
    func adopt() async throws
}

/// The takeover as a step of the launch.
@MainActor
protocol OldDataTakingOver {
    /// False when the launch must stop here.
    func takeOver() async -> Bool
}

/// Tells the user that the takeover failed.
@MainActor
protocol OldDataFailureNotifying {
    func show(_ error: Error)
}

@MainActor
struct OldDataTakeoverStep: OldDataTakingOver {
    let adopter: OldDataAdopting
    let notice: OldDataFailureNotifying
    let app: AppQuitting

    func takeOver() async -> Bool {
        do {
            try await adopter.adopt()
            return true
        } catch {
            notice.show(error)
            app.quit()
            return false
        }
    }
}

struct OldDataFailureNoticeImpl: OldDataFailureNotifying {
    func show(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "OmniEmu could not take over your library from Mamer")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

enum OldNameTakeoverError: LocalizedError {
    case oldAppIsRunning

    var errorDescription: String? {
        switch self {
        case .oldAppIsRunning: String(localized: "Mamer is still running. Quit it, then open OmniEmu again.")
        }
    }
}

/// The settings `defaults` keeps for an app, by bundle identifier.
protocol PreferenceDomainStoring: Sendable {
    func settings(of bundleID: String) -> [String: Any]
    func replaceSettings(of bundleID: String, with settings: [String: Any])
}

/// `UserDefaults` is safe to use from any thread.
struct PreferenceDomainStoreImpl: PreferenceDomainStoring, @unchecked Sendable {
    let defaults: UserDefaults

    func settings(of bundleID: String) -> [String: Any] { defaults.persistentDomain(forName: bundleID) ?? [:] }
    func replaceSettings(of bundleID: String, with settings: [String: Any]) {
        defaults.setPersistentDomain(settings, forName: bundleID)
    }
}

struct OldNameTakeoverImpl: OldDataAdopting {
    static let oldBundleIDs = ["com.tlee.Mamer", "com.tlee.Mamer.Player"]
    /// Set in the new settings once they hold the old ones, so that a
    /// setting removed later does not come back.
    static let settingsTakenKey = "TookOverMamerSettings"

    let files: FileReading & FileWriting & FileRelocating & UserFolderLocating
    let preferences: PreferenceDomainStoring
    let credentials: CredentialAdopting
    let isRunning: @Sendable (_ bundleID: String) -> Bool

    /// Away from the main thread, as it moves files.
    func adopt() async throws {
        try await Task.detached { [self] in try adoptNow() }.value
    }

    private struct Move {
        let old, new: URL
    }

    func adoptNow() throws {
        let support = move(in: files.applicationSupportDirectory), caches = move(in: files.cachesDirectory)
        let takesFolders = [support, caches].contains(where: isPending)
        let takesSettings = Self.oldBundleIDs.contains(where: hasUntakenSettings)
        guard takesFolders || takesSettings else { return }
        guard !Self.oldBundleIDs.contains(where: isRunning) else { throw OldNameTakeoverError.oldAppIsRunning }

        if isPending(caches) { try files.moveItem(at: caches.old, to: caches.new) }
        if isPending(support) {
            // Before the move, so that no failure leaves a config that names
            // folders which are gone.
            try repointConfig(in: support.old, moves: [support, caches])
            try files.moveItem(at: support.old, to: support.new)
        }
        for backup in emulatorBackups where isPending(backup) {
            try files.moveItem(at: backup.old, to: backup.new)
        }
        guard takesSettings else { return }
        credentials.adoptCredentials(from: "com.tlee.Mamer.metadata-sources")
        Self.oldBundleIDs.forEach(takeSettings)
    }

    // MARK: - Files

    private func move(in folder: URL) -> Move {
        Move(
            old: folder.appendingPathComponent("Mamer", isDirectory: true),
            new: folder.appendingPathComponent("OmniEmu", isDirectory: true)
        )
    }

    /// The user's own emulator settings, set aside for a game that has not
    /// given them back yet.
    private var emulatorBackups: [Move] {
        [("PCSX2/inis/PCSX2.ini", "usb-backup"), ("rpcs3/LogitechG27.yml", "backup")].map { file, suffix in
            let settings = files.applicationSupportDirectory.appendingPathComponent(file, isDirectory: false)
            return Move(
                old: settings.appendingPathExtension("mamer-" + suffix), new: settings.appendingPathExtension("omniemu-" + suffix)
            )
        }
    }

    private func isPending(_ move: Move) -> Bool {
        files.fileExists(atPath: move.old.path) && !files.fileExists(atPath: move.new.path)
    }

    /// The config names its folders, and programs inside them, by full path.
    private func repointConfig(in folder: URL, moves: [Move]) throws {
        let url = folder.appendingPathComponent("config.plist", isDirectory: false)
        guard files.fileExists(atPath: url.path) else { return }
        let config: Any
        do {
            config = try PropertyListSerialization.propertyList(from: files.readData(from: url), format: nil)
        } catch CocoaError.propertyListReadCorrupt {
            // Loading sets a damaged config aside and tells the user.
            return
        }
        let repointed = Self.repoint(config, moves: moves)
        let data = try PropertyListSerialization.data(fromPropertyList: repointed, format: .xml, options: 0)
        try files.writeData(data, to: url, options: .atomic)
    }

    private static func repoint(_ value: Any, moves: [Move]) -> Any {
        switch value {
        case let text as String:
            for move in moves where text == move.old.path || text.hasPrefix(move.old.path + "/") {
                return move.new.path + text.dropFirst(move.old.path.count)
            }
            return text
        case let list as [Any]: return list.map { repoint($0, moves: moves) }
        case let entries as [String: Any]: return entries.mapValues { repoint($0, moves: moves) }
        default: return value
        }
    }

    // MARK: - Settings

    private static func newBundleID(for old: String) -> String { old.replacingOccurrences(of: "Mamer", with: "OmniEmu") }

    private func hasUntakenSettings(_ old: String) -> Bool {
        !preferences.settings(of: old).isEmpty
            && preferences.settings(of: Self.newBundleID(for: old))[Self.settingsTakenKey] == nil
    }

    private func takeSettings(of old: String) {
        guard hasUntakenSettings(old) else { return }
        let new = Self.newBundleID(for: old)
        var settings = preferences.settings(of: old).merging(preferences.settings(of: new)) { _, current in current }
        settings[Self.settingsTakenKey] = true
        preferences.replaceSettings(of: new, with: settings)
    }
}
