import Foundation

/// AppKit-free text for the Controllers tab's per-game overrides list.
enum PerGameControlsSummary {
    /// One line per game with overrides, in rom set order, e.g.
    /// "hotd: Light gun devices 3 / 4; ports P1_BUTTON1, P2_BUTTON1".
    static func lines(for mappings: [String: MAMEGameMapping]) -> [String] {
        mappings
            .filter { !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
            .map { name, mapping in "\(name): \(details(of: mapping))" }
    }

    private static func details(of mapping: MAMEGameMapping) -> String {
        var parts: [String] = []
        for kind in MAMEMappingResolver.mappedKinds.sorted(by: { $0.label < $1.label }) {
            guard let assignment = mapping.assignment(for: kind) else { continue }
            parts.append("\(kind.label) devices \(assignment.player1Index) / \(assignment.player2Index)")
        }
        if !mapping.ports.isEmpty {
            parts.append("ports " + mapping.ports.sorted.map(\.port).joined(separator: ", "))
        }
        return parts.joined(separator: "; ")
    }
}
