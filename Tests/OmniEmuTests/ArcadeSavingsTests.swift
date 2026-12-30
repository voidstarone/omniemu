import XCTest
@testable import OmniEmu

final class ArcadeSavingsTests: XCTestCase {
    private func price(_ amount: String, _ currency: String) throws -> CoinPrice {
        CoinPrice(amount: try XCTUnwrap(Decimal(string: amount)), currency: currency, locale: Locale(identifier: "en_GB"))
    }

    func testTheSumOutlivesTheAppAndKeepsCurrenciesApart() async throws {
        let fs = FakeFS()
        let store = ArcadeSavingsStoreImpl(paths: .fixture, fs: fs)
        for _ in 0 ..< 3 { await store.add(coins: 1, at: try price("0.2", "GBP")) }
        await store.add(coins: 2, at: try price("100", "JPY"))
        let reopened = ArcadeSavingsStoreImpl(paths: .fixture, fs: fs)
        await reopened.add(coins: 1, at: try price("0.5", "GBP"))
        let savings = await ArcadeSavingsStoreImpl(paths: .fixture, fs: fs).savings()
        XCTAssertEqual(savings.coins, 6)
        XCTAssertEqual(savings.amounts, ["GBP": try XCTUnwrap(Decimal(string: "1.1")), "JPY": 200])
    }

    func testNothingIsSavedBeforeTheFirstCoin() async {
        let savings = await ArcadeSavingsStoreImpl(paths: .fixture, fs: FakeFS()).savings()
        XCTAssertEqual(savings, ArcadeSavings())
    }
}

@MainActor
final class DonationAskingTests: XCTestCase {
    private struct Saved: ArcadeSavingsReading {
        var sum = ArcadeSavings()
        func savings() async -> ArcadeSavings { sum }
    }

    private let suite = "omniemu-donations-\(UUID().uuidString)"
    private let price = CoinPrice(amount: 1, currency: "GBP", locale: Locale(identifier: "en_GB"))

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    /// As after a restart: only what is stored is known.
    private func asking(pounds: Int) throws -> DonationAskingImpl {
        var saved = Saved()
        saved.sum.add(coins: pounds, at: price)
        return DonationAskingImpl(savings: saved, defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    func testItAsksAtAFairSumAndThenOnlyOnceThatDoubled() async throws {
        var answers: [String?] = []
        for pounds in [9, 10, 11, 19, 20, 39, 40] { answers.append(await try asking(pounds: pounds).sumToAskWith(at: price)) }
        XCTAssertEqual(answers, [nil, "£10", nil, nil, "£20", nil, "£40"])
    }

    func testItNeverAsksAgainOnceToldSo() async throws {
        try asking(pounds: 10).neverAskAgain()
        let sum = await try asking(pounds: 1000).sumToAskWith(at: price)
        XCTAssertNil(sum)
    }
}
