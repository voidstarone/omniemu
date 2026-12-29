import XCTest
@testable import OmniEmu

final class CoinBankTests: XCTestCase {
    func testInsertAddsOneCredit() {
        var bank = CoinBank()
        XCTAssertTrue(bank.insert())
        XCTAssertTrue(bank.insert())
        XCTAssertEqual(bank.credits, 2)
    }

    func testFullBankRefusesCoins() {
        var bank = CoinBank()
        for _ in 0..<CoinBank.capacity {
            XCTAssertTrue(bank.insert())
        }
        XCTAssertTrue(bank.isFull)
        XCTAssertFalse(bank.insert())
        XCTAssertEqual(bank.credits, CoinBank.capacity)
    }

    func testWithdrawAllEmptiesTheBank() {
        var bank = CoinBank()
        bank.insert()
        bank.insert()
        bank.insert()
        XCTAssertEqual(bank.withdrawAll(), 3)
        XCTAssertEqual(bank.credits, 0)
        XCTAssertEqual(bank.withdrawAll(), 0)
    }
}
