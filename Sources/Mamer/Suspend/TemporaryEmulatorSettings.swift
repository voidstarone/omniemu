import Foundation

/// One line of an emulator's settings file. `value` is the raw text after
/// the equals sign, quotes included.
struct EmulatorSetting: Codable, Equatable, Sendable {
    /// Nil for formats without sections (retroarch.cfg).
    var section: String?
    var key: String
    var value: String?

    /// The key's current value in `text`, nil when absent.
    func currentValue(in text: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        return lines[scope(in: lines) ?? 0..<0].lazy.compactMap(value(inLine:)).first
    }

    /// `text` with the key set to `value`, or its line removed for nil.
    /// Every other line stays as it is, so undoing an edit restores the
    /// file byte for byte.
    func applied(to text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        let lineEnd = lines.first?.hasSuffix("\r") == true ? "\r" : ""
        let replacement = value.map { ["\(key) = \($0)\(lineEnd)"] } ?? []
        guard let scope = scope(in: lines) else {
            guard let section, !replacement.isEmpty else { return text }
            return INISectionEditor.replacingSection(section, body: ["\(key) = \(value ?? "")"], in: text)
        }
        if let index = lines[scope].firstIndex(where: { value(inLine: $0) != nil }) {
            lines.replaceSubrange(index...index, with: replacement)
        } else {
            // After the last line with content, before any blank ones.
            let last = lines[scope].lastIndex { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            lines.insert(contentsOf: replacement, at: last.map { $0 + 1 } ?? scope.lowerBound)
        }
        return lines.joined(separator: "\n")
    }

    /// The lines the key may be on: the section's body, or the whole file
    /// without a section. Nil when the section is missing.
    private func scope(in lines: [String]) -> Range<Int>? {
        guard let section else { return lines.indices }
        let trimmed = lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let header = trimmed.firstIndex(of: "[\(section)]") else { return nil }
        let end = trimmed[(header + 1)...].firstIndex { $0.hasPrefix("[") && $0.hasSuffix("]") }
        return (header + 1)..<(end ?? lines.count)
    }

    private func value(inLine line: String) -> String? {
        guard let equals = line.firstIndex(of: "="),
              line[..<equals].trimmingCharacters(in: .whitespaces) == key else { return nil }
        return line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Changes emulator settings for the length of one game and puts the user's
/// own values back afterwards. Emulators rewrite their settings file while
/// they run, so the originals can only return once the process is gone.
/// They are kept on disk meanwhile, in case Mamer quits first.
@MainActor
final class TemporaryEmulatorSettings {
    struct Change: Codable, Equatable {
        let path: String
        /// The setting with the user's value.
        let original: EmulatorSetting
        let temporaryValue: String?
    }

    private let journal: JSONFileStore<[Change]>
    private let fs: FileSystem

    init(paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        journal = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("emulator-settings-to-restore.json"),
            fs: fs,
            label: "TemporaryEmulatorSettings"
        )
        self.fs = fs
    }

    /// Applies `settings` to `file`. False when the file is missing or
    /// cannot be edited; it is then left as it was.
    func apply(_ settings: [EmulatorSetting], to file: URL) -> Bool {
        restore()
        guard var text = EmulatorConfigFileReader(fileSystem: fs).read(file).text else { return false }
        var changes: [Change] = []
        for setting in settings {
            var original = setting
            original.value = setting.currentValue(in: text)
            guard original != setting else { continue }
            changes.append(Change(path: file.path, original: original, temporaryValue: setting.value))
            text = setting.applied(to: text)
        }
        guard !changes.isEmpty else { return true }
        // The originals must be safe before the file changes.
        journal.save(changes)
        guard journal.load() == changes, write(text, to: file) else {
            journal.save([])
            return false
        }
        return true
    }

    /// Puts back every value still as Mamer set it; one the user changed
    /// during the game stays.
    func restore() {
        let changes = journal.load() ?? []
        guard !changes.isEmpty else { return }
        var unfinished: [Change] = []
        for (path, changes) in Dictionary(grouping: changes, by: \.path) {
            let file = URL(fileURLWithPath: path)
            guard let text = EmulatorConfigFileReader(fileSystem: fs).read(file).text else { continue }
            let restored = changes.reduce(text) { text, change in
                change.original.currentValue(in: text) == change.temporaryValue
                    ? change.original.applied(to: text)
                    : text
            }
            if restored != text, !write(restored, to: file) { unfinished += changes }
        }
        journal.save(unfinished)
    }

    private func write(_ text: String, to file: URL) -> Bool {
        do {
            try fs.writeData(Data(text.utf8), to: file, options: .atomic)
            return true
        } catch {
            NSLog("Mamer: cannot write %@: %@", file.path, error.localizedDescription)
            return false
        }
    }
}
