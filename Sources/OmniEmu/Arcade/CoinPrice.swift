import Foundation

/// What a coin for an arcade cabinet costs.
struct CoinPrice: Equatable, Sendable {
    let amount: Decimal
    /// An ISO 4217 code.
    let currency: String
    /// How the user writes numbers.
    let locale: Locale

    /// As on a coin slot: 25¢, 50p, £1 or ¥100.
    var text: String {
        let hundredths = amount * 100
        if amount < 1, hundredths.isWhole, let sign = Self.hundredthSigns[currency] {
            return hundredths.formatted(.number.grouping(.never).locale(locale)) + sign
        }
        return written(amount)
    }

    func total(of coins: Int) -> String { written(amount * Decimal(coins)) }

    private func written(_ amount: Decimal) -> String {
        let style = Decimal.FormatStyle.Currency(code: currency, locale: locale).presentation(.narrow)
        return amount.formatted(amount.isWhole ? style.precision(.fractionLength(0)) : style)
    }

    /// Where prices below one are written in the smaller unit.
    private static let hundredthSigns = [
        "USD": "¢", "CAD": "¢", "MXN": "¢", "GBP": "p", "AUD": "c", "NZD": "c", "ZAR": "c",
    ]
}

private extension Decimal {
    var isWhole: Bool {
        var value = self, rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        return rounded == self
    }
}

/// The user's own price; what is nil follows the Mac's region.
struct CoinPriceChoice: Codable, Equatable, Sendable {
    var amount: Decimal?
    var currency: String?
}

/// Decides what a coin costs: what the user chose, else a usual coin of the
/// currency the Mac is set to.
struct CoinPricing: Sendable {
    let locale: Locale

    /// Coins that arcades took, by currency.
    private static let usualCoins: [String: Decimal] = [
        "USD": Decimal(25) / 100, "CAD": Decimal(25) / 100, "GBP": Decimal(20) / 100, "EUR": Decimal(20) / 100,
        "AUD": Decimal(20) / 100, "NZD": Decimal(20) / 100, "CHF": Decimal(20) / 100, "JPY": 100, "KRW": 100,
        "BRL": Decimal(25) / 100, "MXN": 1, "SEK": 1, "NOK": 1, "DKK": 1, "PLN": 1, "HKD": 1, "TWD": 5, "CNY": 1, "INR": 1,
        "ZAR": 1,
    ]

    /// About ten dollars' worth, by currency.
    private static let fairSums: [String: Decimal] = [
        "USD": 10, "GBP": 10, "EUR": 10, "CHF": 10, "CAD": 15, "AUD": 15, "NZD": 15, "JPY": 1500, "KRW": 15000, "BRL": 50,
        "MXN": 200, "SEK": 100, "NOK": 100, "DKK": 75, "PLN": 40, "HKD": 80, "TWD": 300, "CNY": 75, "INR": 1000, "ZAR": 200,
    ]

    /// Enough saved to ask for a donation; fifty usual coins where no sum is
    /// known.
    static func fairSum(in currency: String) -> Decimal { fairSums[currency] ?? (usualCoins[currency] ?? 1) * 50 }

    var macCurrency: String { locale.currency?.identifier ?? "USD" }

    /// Those to choose from, by name.
    var currencies: [(code: String, name: String)] {
        Set(Self.usualCoins.keys).union([macCurrency])
            .map { ($0, locale.localizedString(forCurrencyCode: $0) ?? $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func price(for choice: CoinPriceChoice) -> CoinPrice {
        let currency = choice.currency ?? macCurrency
        return CoinPrice(amount: choice.amount ?? Self.usualCoins[currency] ?? 1, currency: currency, locale: locale)
    }

    /// An amount as the user would type it.
    func input(_ amount: Decimal) -> String { amount.formatted(.number.grouping(.never).locale(locale)) }
}

/// The price in force.
@MainActor
protocol CoinPriceReading: AnyObject {
    var price: CoinPrice { get }
}

@MainActor
final class CoinPriceTag: CoinPriceReading {
    var price: CoinPrice

    init(price: CoinPrice) { self.price = price }
}

/// What a game would have cost at the arcade.
struct ArcadeBill: Equatable {
    let coins: Int
    let price: CoinPrice

    /// Nil when nobody put a coin in.
    init?(coins: Int, price: CoinPrice) {
        guard coins > 0 else { return nil }
        self.coins = coins
        self.price = price
    }

    var title: String { String(localized: "At the arcade, this would have cost \(price.total(of: coins))") }
    var details: String { String(localized: "Coins: \(coins) × \(price.text)") }
}
