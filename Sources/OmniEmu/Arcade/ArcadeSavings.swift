import Foundation

/// What the user would have spent at the arcade so far, in all games.
struct ArcadeSavings: Codable, Equatable, Sendable {
    private(set) var coins = 0
    /// By ISO 4217 code: a sum in one currency says nothing about another.
    private(set) var amounts: [String: Decimal] = [:]

    mutating func add(coins: Int, at price: CoinPrice) {
        self.coins += coins
        amounts[price.currency, default: 0] += price.amount * Decimal(coins)
    }
}

/// Told about every coin that falls.
protocol ArcadeSavingsRecording: Sendable {
    func add(coins: Int, at price: CoinPrice) async
}

protocol ArcadeSavingsReading: Sendable {
    func savings() async -> ArcadeSavings
}

/// Keeps them as JSON in Application Support. An actor, so that the disk is
/// never waited for on the main thread.
actor ArcadeSavingsStoreImpl: ArcadeSavingsRecording, ArcadeSavingsReading {
    private let file: JSONFileStore<ArcadeSavings>
    /// Nil until first needed.
    private var loaded: ArcadeSavings?

    init(paths: AppPaths, fs: FileSystem) {
        file = JSONFileStore(
            fileURL: paths.supportDirectory.appendingPathComponent("arcade-savings.json", isDirectory: false),
            fs: fs, label: "ArcadeSavingsStore"
        )
    }

    func savings() -> ArcadeSavings {
        if let loaded { return loaded }
        let stored = file.load() ?? ArcadeSavings()
        loaded = stored
        return stored
    }

    func add(coins: Int, at price: CoinPrice) {
        var sum = savings()
        sum.add(coins: coins, at: price)
        loaded = sum
        file.save(sum)
    }
}
