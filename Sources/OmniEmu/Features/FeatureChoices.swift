import Foundation

/// Which features are turned on or off, as the config stores them:
/// only what differs from a feature's default. Ids this build does not know
/// are kept for the build that does.
struct FeatureChoices: Equatable, Sendable {
    private var isOnByID: [String: Bool] = [:]

    func isOn(_ feature: AppFeature) -> Bool {
        isOnByID[feature.id] ?? feature.isOnByDefault
    }

    mutating func set(_ feature: AppFeature, isOn: Bool) {
        isOnByID[feature.id] = isOn == feature.isOnByDefault ? nil : isOn
    }
}

extension FeatureChoices: Codable {
    init(from decoder: Decoder) throws {
        isOnByID = try decoder.singleValueContainer().decode([String: Bool].self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(isOnByID)
    }
}
