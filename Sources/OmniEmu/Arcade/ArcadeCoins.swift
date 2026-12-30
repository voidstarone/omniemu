import Foundation

/// How many coins the user put in, in one game or in all of them. Only how
/// many: what they are worth is nobody's business here.
struct ArcadeCoins: Codable, Equatable, Sendable {
    var coins = 0

    var text: String { String(localized: "Coins inserted: \(coins)") }
}

/// Told about every coin that falls.
protocol ArcadeCoinCounting: Sendable {
    func add(coins: Int) async
}

protocol ArcadeCoinReading: Sendable {
    /// In all games so far.
    func total() async -> ArcadeCoins
}

/// Keeps the count as JSON in Application Support. An actor, so that the disk
/// is never waited for on the main thread. It holds nothing in memory, so
/// that whoever reads the count sees every coin.
actor ArcadeCoinStoreImpl: ArcadeCoinCounting, ArcadeCoinReading {
    private let file: JSONFileStore<ArcadeCoins>

    init(paths: AppPaths, fs: FileSystem) {
        file = JSONFileStore(
            // Named when it held sums of money too, which are ignored.
            fileURL: paths.supportDirectory.appendingPathComponent("arcade-savings.json", isDirectory: false),
            fs: fs, label: "ArcadeCoinStore"
        )
    }

    func total() -> ArcadeCoins { file.load() ?? ArcadeCoins() }

    func add(coins: Int) {
        var sum = total()
        sum.coins += coins
        file.save(sum)
    }
}
