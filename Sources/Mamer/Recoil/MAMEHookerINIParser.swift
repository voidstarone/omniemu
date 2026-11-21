import Foundation

/// Per-game recoil mapping in MAMEHooker INI format. Files are looked up as
/// "<iniDirectory>/<game>.ini" on `mame_start`.
///
/// Supported subset of the MAMEHooker format:
/// ```
/// [General]
/// MameStart=cmo1,cmw1 ZS
/// MameStop=cmw1 ZX,cmc1
/// [Output]
/// P1_Gun_Recoil=cmw1 Z5|cmw1 Z5
/// P1_Ammo=cmw1 Z%s%
/// ```
/// Actions: `cmo<N>` open port N, `cmc<N>` close port N, `cmw<N> <bytes>`
/// write bytes to port N (1-based, matching the gun order detected at
/// launch). `%s%` is replaced with the output value. With `|`, the left side
/// fires on value 0 and the right side on value 1; without `|` the action
/// fires on every change with `%s%` substituted.
struct MAMEHookerINI: Sendable {
    struct OutputRule: Sendable {
        var onZero: [String] = []
        var onOne: [String] = []
        /// True when the line has no `|`: fire on every value change.
        var firesOnEveryChange = false
    }

    var startActions: [String] = []
    var stopActions: [String] = []
    /// Output name (lowercased) to rule.
    var outputs: [String: OutputRule] = [:]
}

enum MAMEHookerINIParser {
    static func parse(_ text: String) -> MAMEHookerINI? {
        var ini = MAMEHookerINI()
        var foundKey = false
        var inGeneralSection = false
        var inOutputSection = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
            if line.hasPrefix("[") {
                let section = line.lowercased()
                inGeneralSection = section.hasPrefix("[general")
                inOutputSection = section.hasPrefix("[output")
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            let lowerKey = key.lowercased()
            // Session-wide actions belong to [General]; ignore them in
            // [Output] or any other section so they cannot override globally.
            if lowerKey == "mamestart" {
                guard inGeneralSection else { continue }
                ini.startActions = splitActions(value)
                foundKey = true
                continue
            }
            if lowerKey == "mamestop" {
                guard inGeneralSection else { continue }
                ini.stopActions = splitActions(value)
                foundKey = true
                continue
            }
            guard inOutputSection else { continue }
            let parts = value.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            var rule = MAMEHookerINI.OutputRule()
            if parts.count == 2 {
                rule.onZero = splitActions(String(parts[0]))
                rule.onOne = splitActions(String(parts[1]))
            } else {
                rule.onOne = splitActions(value)
                rule.firesOnEveryChange = true
            }
            ini.outputs[lowerKey] = rule
            foundKey = true
        }
        return foundKey ? ini : nil
    }

    static func splitActions(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.lowercased() != "nul" }
    }
}
