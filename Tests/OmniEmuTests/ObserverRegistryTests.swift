import XCTest
@testable import OmniEmu

final class ObserverRegistryTests: XCTestCase {
    func testNotifyReachesEveryObserverWithTheValue() {
        var registry = ObserverRegistry<Int>()
        var first: [Int] = []
        var second: [Int] = []
        registry.add { first.append($0) }
        registry.add { second.append($0) }

        registry.notify(7)
        registry.notify(8)

        XCTAssertEqual(first, [7, 8])
        XCTAssertEqual(second, [7, 8])
    }

    func testRemovedObserverIsNotNotified() {
        var registry = ObserverRegistry<Void>()
        var removedCalls = 0
        var keptCalls = 0
        let token = registry.add { removedCalls += 1 }
        registry.add { keptCalls += 1 }

        registry.remove(token)
        registry.notify(())

        XCTAssertEqual(removedCalls, 0)
        XCTAssertEqual(keptCalls, 1)
    }

    func testTokensAreUniqueAndRemovingUnknownTokenIsHarmless() {
        var registry = ObserverRegistry<Void>()
        let a = registry.add {}
        let b = registry.add {}
        XCTAssertNotEqual(a, b)
        registry.remove(UUID())
        registry.remove(a)
        registry.remove(a)
        registry.notify(())
    }

    func testNotifyWithNoObserversIsANoOp() {
        ObserverRegistry<String>().notify("x")
    }
}
