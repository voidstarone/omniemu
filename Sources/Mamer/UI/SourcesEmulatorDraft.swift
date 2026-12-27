import Foundation

/// The four per-emulator text fields of the Game Sources tab. Each case
/// owns how its text reads from and writes to an `EmulatorConfig`, so the
/// view dispatches on the field's identifier instead of scanning fields.
enum SourcesDetailField: String, CaseIterable {
    case displayName
    case executable
    case extraArgs
    case lightgunArgs

    /// The text the field shows for an emulator.
    func text(for emulator: EmulatorConfig) -> String {
        switch self {
        case .displayName: return emulator.displayName
        case .executable: return emulator.executable
        case .extraArgs: return PreferencesModel.formatArguments(emulator.extraArgs)
        case .lightgunArgs: return PreferencesModel.formatArguments(emulator.lightgunExtraArgs)
        }
    }

    /// Writes the field's live text into the emulator.
    func apply(_ text: String, to emulator: inout EmulatorConfig) {
        switch self {
        case .displayName: emulator.displayName = text
        case .executable: emulator.executable = text
        case .extraArgs: emulator.extraArgs = PreferencesModel.parseArguments(text)
        case .lightgunArgs: emulator.lightgunExtraArgs = PreferencesModel.parseArguments(text)
        }
    }

    /// The text the field should show once editing ends, when it differs
    /// from what was typed: the executable path has "~" expanded.
    func committedText(for text: String) -> String? {
        guard self == .executable else { return nil }
        let expanded = PreferencesModel.expandPath(text)
        guard !expanded.isEmpty, expanded != text else { return nil }
        return expanded
    }
}

/// The draft emulator list behind the Game Sources tab plus the selected
/// emulator. AppKit-free: the tab's table sections read and mutate it, and
/// the editing rules are unit tested without a window.
@MainActor
final class SourcesEmulatorDraft {
    private(set) var emulators: [EmulatorConfig] = []
    private(set) var selectedIndex: Int?

    /// Emulator table column identifiers.
    enum EmulatorColumn: String {
        case name
        case backend
        case executable
        case media
    }

    /// Media directory table column identifiers.
    enum MediaColumn: String {
        case path
        case group
    }

    // MARK: - Emulators

    /// Replaces the whole list; the selection is cleared until `select`.
    func replaceEmulators(_ emulators: [EmulatorConfig]) {
        self.emulators = emulators
        selectedIndex = nil
    }

    /// Selects a row; an out-of-range or nil row clears the selection.
    func select(_ index: Int?) {
        if let index, emulators.indices.contains(index) {
            selectedIndex = index
        } else {
            selectedIndex = nil
        }
    }

    /// The row to select after a reload that asked for `index`: the
    /// requested row when it exists, else the first row, else none.
    func selectionAfterReload(requesting index: Int?) -> Int? {
        if let index, emulators.indices.contains(index) {
            return index
        }
        return emulators.indices.first
    }

    var selectedEmulator: EmulatorConfig? {
        selectedIndex.map { emulators[$0] }
    }

    /// Appends an emulator and returns its row.
    @discardableResult
    func append(_ emulator: EmulatorConfig) -> Int {
        emulators.append(emulator)
        return emulators.count - 1
    }

    /// Removes the selected emulator. Returns it with the row to select
    /// next (the same position, clamped), or nil without a selection.
    func removeSelected() -> (removed: EmulatorConfig, nextSelection: Int?)? {
        guard let index = selectedIndex else { return nil }
        let removed = emulators.remove(at: index)
        selectedIndex = nil
        let next = emulators.isEmpty ? nil : min(index, emulators.count - 1)
        return (removed, next)
    }

    /// Mutates the selected emulator; false without a selection.
    @discardableResult
    func updateSelected(_ mutate: (inout EmulatorConfig) -> Void) -> Bool {
        guard let index = selectedIndex else { return false }
        mutate(&emulators[index])
        return true
    }

    /// Cell text for the emulator table.
    func emulatorValue(row: Int, column: String) -> String? {
        guard emulators.indices.contains(row),
              let column = EmulatorColumn(rawValue: column) else { return nil }
        let emulator = emulators[row]
        switch column {
        case .name: return emulator.displayName
        case .backend: return emulator.id
        case .executable: return emulator.executable
        case .media: return String(emulator.mediaDirectories.count)
        }
    }

    // MARK: - Media directories (of the selected emulator)

    var mediaDirectories: [MediaDirectoryConfig] {
        selectedEmulator?.mediaDirectories ?? []
    }

    /// Cell text for the media table: the group hint in the Group column
    /// (blank when unset), the path in every other column.
    func mediaValue(row: Int, column: String) -> String? {
        let directories = mediaDirectories
        guard selectedIndex != nil, directories.indices.contains(row) else { return nil }
        let directory = directories[row]
        return column == MediaColumn.group.rawValue ? (directory.group ?? "") : directory.path
    }

    /// Appends directories without a group hint. Returns the row of the
    /// last one added, or nil when nothing was added.
    func addMediaDirectories(_ paths: [String]) -> Int? {
        guard !paths.isEmpty, let index = selectedIndex else { return nil }
        for path in paths {
            emulators[index].mediaDirectories.append(MediaDirectoryConfig(path: path, group: nil))
        }
        return emulators[index].mediaDirectories.count - 1
    }

    /// Removes one directory from the config; false for an invalid row.
    @discardableResult
    func removeMediaDirectory(at row: Int) -> Bool {
        guard let index = selectedIndex,
              emulators[index].mediaDirectories.indices.contains(row) else { return false }
        emulators[index].mediaDirectories.remove(at: row)
        return true
    }

    /// Stores an edited path. False when nothing changed: the row does not
    /// exist, or the text is blank (Remove is how a directory goes away).
    @discardableResult
    func setMediaPath(_ text: String?, at row: Int) -> Bool {
        guard let index = selectedIndex,
              emulators[index].mediaDirectories.indices.contains(row),
              let path = Self.editedPath(text, replacing: emulators[index].mediaDirectories[row].path)
        else { return false }
        emulators[index].mediaDirectories[row].path = path
        return true
    }

    /// The path an edit of `current` stores: trimmed and tilde-expanded,
    /// nil when that is blank or no change.
    private nonisolated static func editedPath(_ text: String?, replacing current: String) -> String? {
        guard let text, text != current else { return nil }
        let path = PreferencesModel.expandPath(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return path.isEmpty || path == current ? nil : path
    }

    /// Stores an edited group hint; blank text clears it. False when the
    /// row does not exist.
    @discardableResult
    func setMediaGroup(_ text: String?, at row: Int) -> Bool {
        guard let index = selectedIndex,
              emulators[index].mediaDirectories.indices.contains(row) else { return false }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        emulators[index].mediaDirectories[row].group = (trimmed?.isEmpty ?? true) ? nil : trimmed
        return true
    }

    // MARK: - Artwork directories (of the selected emulator)

    var artworkDirectories: [String] {
        selectedEmulator?.artworkDirectories ?? []
    }

    func artworkValue(row: Int) -> String? {
        let directories = artworkDirectories
        guard selectedIndex != nil, directories.indices.contains(row) else { return nil }
        return directories[row]
    }

    /// Appends directories. Returns the row of the last one added, or nil
    /// when nothing was added.
    func addArtworkDirectories(_ paths: [String]) -> Int? {
        guard !paths.isEmpty, let index = selectedIndex else { return nil }
        emulators[index].artworkDirectories.append(contentsOf: paths)
        return emulators[index].artworkDirectories.count - 1
    }

    /// Removes one directory from the config; false for an invalid row.
    @discardableResult
    func removeArtworkDirectory(at row: Int) -> Bool {
        guard let index = selectedIndex,
              emulators[index].artworkDirectories.indices.contains(row) else { return false }
        emulators[index].artworkDirectories.remove(at: row)
        return true
    }

    /// Stores an edited path; false when nothing changed (see
    /// `setMediaPath`).
    @discardableResult
    func setArtworkPath(_ text: String?, at row: Int) -> Bool {
        guard let index = selectedIndex,
              emulators[index].artworkDirectories.indices.contains(row),
              let path = Self.editedPath(text, replacing: emulators[index].artworkDirectories[row])
        else { return false }
        emulators[index].artworkDirectories[row] = path
        return true
    }

    // MARK: - New sources

    /// The emulator the Add Game Source sheet produces: the executable is
    /// trimmed and tilde-expanded, and a blank name falls back to the
    /// backend's display name.
    nonisolated static func newEmulator(backendID: String, name: String, executable: String) -> EmulatorConfig {
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return EmulatorConfig(
            id: backendID,
            displayName: displayName.isEmpty ? PreferencesModel.backendDisplayName(backendID) : displayName,
            executable: PreferencesModel.expandPath(
                executable.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
    }
}
