import AppKit

/// Where users can give something back.
enum DonationPage {
    static let url = URL(string: "https://buymeacoffee.com/voidstarone")!
}

/// Decides when to ask for a donation: once the user has saved a fair sum
/// at the arcade, and after that only when it has doubled.
@MainActor
protocol DonationAsking: AnyObject {
    /// What the user saved, when it is time to ask. That counts as asked.
    func sumToAskWith(at price: CoinPrice) async -> String?
    func neverAskAgain()
}

@MainActor
final class DonationAskingImpl: DonationAsking {
    private static let isOffKey = "DonationPromptIsOff"
    private static let askedKey = "DonationPromptLastSums"

    private let savings: ArcadeSavingsReading
    private let defaults: UserDefaults

    init(savings: ArcadeSavingsReading, defaults: UserDefaults) {
        self.savings = savings
        self.defaults = defaults
    }

    func sumToAskWith(at price: CoinPrice) async -> String? {
        guard !defaults.bool(forKey: Self.isOffKey), let sum = await savings.savings().amounts[price.currency] else { return nil }
        var asked = defaults.dictionary(forKey: Self.askedKey) as? [String: String] ?? [:]
        let last = asked[price.currency].flatMap { Decimal(string: $0, locale: Self.storedLocale) } ?? 0
        guard sum >= max(CoinPricing.fairSum(in: price.currency), last * 2) else { return nil }
        asked[price.currency] = NSDecimalNumber(decimal: sum).description(withLocale: Self.storedLocale)
        defaults.set(asked, forKey: Self.askedKey)
        return CoinPrice(amount: sum, currency: price.currency, locale: price.locale).total(of: 1)
    }

    func neverAskAgain() { defaults.set(true, forKey: Self.isOffKey) }

    private static let storedLocale = Locale(identifier: "en_US_POSIX")
}

/// Asks in a sheet on the library.
@MainActor
struct DonationPrompt {
    let asking: DonationAsking
    let links: LinkOpening

    static func text(sum: String) -> String {
        String(localized: "You’ve saved \(sum) at the arcade with OmniEmu. Buy me a coffee?")
    }

    /// - Parameter bill: of the game that just ended, told along with it.
    func show(sum: String, bill: ArcadeBill?, on window: NSWindow) {
        let alert = NSAlert()
        alert.messageText = bill?.title ?? Self.text(sum: sum)
        alert.informativeText = bill.map { "\($0.details)\n\n\(Self.text(sum: sum))" } ?? ""
        alert.addButton(withTitle: String(localized: "Buy Me a Coffee"))
        alert.addButton(withTitle: String(localized: "Not Now")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: String(localized: "Don’t Ask Again"))
        alert.beginSheetModal(for: window) { [asking, links] response in
            switch response {
            case .alertFirstButtonReturn: links.open(DonationPage.url)
            case .alertThirdButtonReturn: asking.neverAskAgain()
            default: break
            }
        }
    }
}
