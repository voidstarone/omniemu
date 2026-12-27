import Foundation

/// RetroArch's file format, shared by retroarch.cfg, remap files and core
/// options: one `key = "value"` per line.
struct RetroArchConfigText {
    private(set) var lines: [(key: String?, text: String)]

    init(_ text: String = "") {
        lines = text.split(whereSeparator: \.isNewline).map { line in
            let text = String(line)
            guard !text.trimmingCharacters(in: .whitespaces).hasPrefix("#"),
                  let equals = text.firstIndex(of: "=") else { return (nil, text) }
            return (text[..<equals].trimmingCharacters(in: .whitespaces), text)
        }
    }

    subscript(key: String) -> String? {
        get {
            lines.first { $0.key == key }.map { line in
                let value = line.text[line.text.index(after: line.text.firstIndex(of: "=")!)...]
                    .trimmingCharacters(in: .whitespaces)
                guard value.hasPrefix("\"") else { return value }
                return String(value.dropFirst().prefix { $0 != "\"" })
            }
        }
        set {
            let line = newValue.map { (key: Optional(key), text: "\(key) = \"\($0)\"") }
            if let index = lines.firstIndex(where: { $0.key == key }) {
                lines.replaceSubrange(index...index, with: line.map { [$0] } ?? [])
            } else if let line {
                lines.append(line)
            }
        }
    }

    mutating func remove(where isUnwanted: (String) -> Bool) {
        lines.removeAll { $0.key.map(isUnwanted) ?? false }
    }

    var keys: [String] { lines.compactMap(\.key) }

    var text: String { lines.map(\.text).joined(separator: "\n") + "\n" }
}
