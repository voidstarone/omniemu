import Foundation

/// A market that had its own names for consoles. Raw values are saved in
/// the config: do not rename them.
enum ConsoleNameRegion: String, Codable, CaseIterable, Sendable {
    case northAmerica, europe, japan, southKorea, brazil

    /// The market a Mac set to `region` is in. Consoles came to the rest of
    /// the Americas under the North American names, to Chinese-speaking
    /// markets as Japanese imports, and everywhere else as in Europe.
    init(macRegion region: Locale.Region?) {
        switch region {
        case nil: self = .northAmerica
        case .japan, .taiwan, .hongKong, .macao, .chinaMainland: self = .japan
        case .southKorea: self = .southKorea
        case .brazil: self = .brazil
        case let region?: self = region.continent == Self.americas ? .northAmerica : .europe
        }
    }

    /// The UN's code for the Americas.
    private static let americas = Locale.Region("019")

    var title: String {
        switch self {
        case .northAmerica: String(localized: "North America")
        case .europe: String(localized: "Europe and Australia")
        case .japan: String(localized: "Japan")
        case .southKorea: String(localized: "South Korea")
        case .brazil: String(localized: "Brazil")
        }
    }
}

/// Decides whose console names to use: the ones the user chose, else those
/// of the region the Mac is set to.
struct ConsoleNaming: Equatable, Sendable {
    let macRegion: ConsoleNameRegion

    func names(for config: AppConfig) -> ConsoleNames {
        ConsoleNames(region: config.consoleNameRegion ?? macRegion)
    }
}
