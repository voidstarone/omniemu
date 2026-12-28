import Foundation

/// The rows of a port override editor, kept AppKit-free so the editing
/// rules are unit tested without a table view. Rows may be incomplete
/// while the user types; `overrides()` decides what can be stored.
struct MAMEPortOverrideRows: Equatable {
    struct Row: Equatable {
        var port: String
        var sequence: String
    }

    private(set) var rows: [Row]

    init(_ overrides: MAMEPortOverrides = MAMEPortOverrides()) {
        rows = overrides.sorted.map { Row(port: $0.port, sequence: $0.sequence) }
    }

    /// Appends an empty row and returns its index.
    @discardableResult
    mutating func addRow() -> Int {
        rows.append(Row(port: "", sequence: ""))
        return rows.count - 1
    }

    mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    mutating func setPort(_ port: String, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].port = port
    }

    mutating func setSequence(_ sequence: String, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].sequence = sequence
    }

    /// The overrides the rows describe. Fully blank rows are ignored (a
    /// row just added and not yet filled in); any other row must validate,
    /// and a port may only appear once. Throws the first problem found.
    func overrides() throws -> MAMEPortOverrides {
        var sequences: [String: String] = [:]
        for row in rows {
            let blank = row.port.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && row.sequence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if blank { continue }
            let entry = try MAMEPortOverrides.validated(port: row.port, sequence: row.sequence)
            guard sequences[entry.port] == nil else {
                throw MAMEPortOverrides.ValidationError(message: String(localized: "\(entry.port) is listed twice; keep one row per port."))
            }
            sequences[entry.port] = entry.sequence
        }
        return MAMEPortOverrides(sequences)
    }
}
