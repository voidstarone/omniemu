import Foundation

/// Serial-to-title mappings read from a PCSX2 GameIndex.yaml. The file ships
/// inside the PCSX2 app bundle (Contents/Resources) and with directory
/// builds (next to the binary), so the emulator keeps the data current.
final class GameIndexStore {
    private var titles: [String: String]?

    /// Where to look for GameIndex.yaml, in probe order.
    private let candidates: [URL]
    private let fs: FileSystem

    init(candidates: [URL], fs: FileSystem = DefaultFileSystem()) {
        self.candidates = candidates
        self.fs = fs
    }

    /// Candidates derived from a configured emulator executable, covering
    /// both app-bundle and directory installs.
    static func standardCandidates(executable: String) -> [URL] {
        let binary = URL(fileURLWithPath: executable)
        let dir = binary.deletingLastPathComponent()
        return [
            dir.appendingPathComponent("GameIndex.yaml"),
            dir.appendingPathComponent("Resources/GameIndex.yaml"),
            dir.deletingLastPathComponent().appendingPathComponent("Resources/GameIndex.yaml"),
        ]
    }

    func title(for serial: String) -> String? {
        loadIfNeeded()
        return titles?[serial]
    }

    private func loadIfNeeded() {
        guard titles == nil else { return }
        for candidate in candidates {
            guard let data = try? fs.readData(from: candidate),
                  let text = String(data: data, encoding: .utf8) else { continue }
            titles = Self.parse(text)
            if titles != nil { return }
        }
        titles = [:]
    }

    /// Line-oriented parser for the GameIndex.yaml shape:
    ///
    ///     SCES-50000:
    ///       name: "Virtua Fighter 4"
    ///       region: "PAL-E"
    ///
    /// Only top-level serial keys and their `name` lines are read; nested
    /// compatibility metadata is skipped.
    nonisolated static func parse(_ text: String) -> [String: String]? {
        var result: [String: String] = [:]
        var currentSerial: String?
        var sawEntry = false

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("---") { continue }

            let leading = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if leading == 0 {
                // Top-level key: "SLUS-20915:" or a YAML document marker.
                if line.hasSuffix(":"), let serial = DiscSerial.fromAny(String(line.dropLast())) {
                    currentSerial = serial
                    sawEntry = true
                } else {
                    currentSerial = nil
                }
                continue
            }
            guard let serial = currentSerial else { continue }
            if line.hasPrefix("name:"), let quoted = parseQuoted(line.dropFirst(5)) {
                result[serial] = quoted
            }
        }
        return sawEntry ? result : nil
    }

    private nonisolated static func parseQuoted(_ fragment: Substring) -> String? {
        let trimmed = fragment.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") else { return nil }
        return String(trimmed.dropFirst().dropLast())
    }
}
