import Foundation

/// AppKit-free model of the Metadata Sources tab: the sources in priority
/// order, each with its on/off state and the platforms it is used for.
struct MetadataSourceList: Equatable {
    struct Row: Equatable {
        let descriptor: AgentDescriptor
        var enabled: Bool
        /// Console keys of the source's platforms the user switched off.
        var excludedPlatforms: Set<String>

        /// "All platforms", or the names of the ones still on.
        var platformSummary: String {
            let used = descriptor.platforms.filter { !excludedPlatforms.contains($0.key) }
            if used.isEmpty { return String(localized: "None") }
            if used.count == ConsoleCatalog.all.count { return String(localized: "All platforms") }
            return used.map(\.title).joined(separator: ", ")
        }
    }

    private(set) var rows: [Row]

    init(descriptors: [AgentDescriptor], settings: MetadataAgentSettings) {
        let byID = Dictionary(descriptors.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        rows = AgentPriority.ordered(known: descriptors.map(\.id), preferred: settings.order)
            .compactMap { byID[$0] }
            .map { descriptor in
                Row(
                    descriptor: descriptor,
                    enabled: !settings.disabled.contains(descriptor.id),
                    excludedPlatforms: Set(settings.excludedPlatforms[descriptor.id] ?? [])
                        .intersection(descriptor.platforms.map(\.key))
                )
            }
    }

    /// Moves a row one place up (`offset` -1) or down (+1); returns its
    /// new index, or nil when it cannot move.
    mutating func move(row: Int, by offset: Int) -> Int? {
        let target = row + offset
        guard rows.indices.contains(row), rows.indices.contains(target) else { return nil }
        rows.swapAt(row, target)
        return target
    }

    mutating func setEnabled(_ enabled: Bool, row: Int) {
        guard rows.indices.contains(row) else { return }
        rows[row].enabled = enabled
    }

    mutating func setPlatform(_ consoleKey: String, used: Bool, row: Int) {
        guard rows.indices.contains(row) else { return }
        if used {
            rows[row].excludedPlatforms.remove(consoleKey)
        } else {
            rows[row].excludedPlatforms.insert(consoleKey)
        }
    }

    /// The list as it is saved in the config.
    var settings: MetadataAgentSettings {
        MetadataAgentSettings(
            order: rows.map(\.descriptor.id),
            disabled: rows.filter { !$0.enabled }.map(\.descriptor.id),
            excludedPlatforms: Dictionary(
                uniqueKeysWithValues: rows
                    .filter { !$0.excludedPlatforms.isEmpty }
                    .map { ($0.descriptor.id, $0.excludedPlatforms.sorted()) }
            )
        )
    }
}
