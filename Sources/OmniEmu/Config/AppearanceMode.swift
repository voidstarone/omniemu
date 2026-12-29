import Foundation

/// Whether OmniEmu's windows are light or dark. Raw values are saved in the
/// config: do not rename them.
enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case light, dark
    /// Follows macOS.
    case automatic

    var title: String {
        switch self {
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        case .automatic: String(localized: "Auto")
        }
    }
}
