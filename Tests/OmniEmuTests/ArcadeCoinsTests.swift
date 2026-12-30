import XCTest
@testable import OmniEmu

final class ArcadeCoinsTests: XCTestCase {
    private let fs = FakeFS()
    private let file = AppPaths.fixture.supportDirectory.appendingPathComponent("arcade-savings.json")

    func testTheCountOutlivesTheApp() async {
        let store = ArcadeCoinStoreImpl(paths: .fixture, fs: fs)
        let none = await store.total()
        XCTAssertEqual(none, ArcadeCoins())
        for _ in 0 ..< 3 { await store.add(coins: 1) }
        let reopened = ArcadeCoinStoreImpl(paths: .fixture, fs: fs)
        await reopened.add(coins: 2)
        let total = await ArcadeCoinStoreImpl(paths: .fixture, fs: fs).total()
        XCTAssertEqual(total.coins, 5)
    }

    func testAnEarlierCountGoesOnWithoutItsMoney() async throws {
        try fs.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(Data(#"{"coins":7,"amounts":{"GBP":1.4}}"#.utf8), to: file, options: [])
        await ArcadeCoinStoreImpl(paths: .fixture, fs: fs).add(coins: 1)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: fs.readData(from: file)) as? [String: Int])
        XCTAssertEqual(saved, ["coins": 8])
    }
}
