import XCTest
@testable import OmniEmu

@MainActor
final class TriggerBrokerTests: XCTestCase {
    private func cursor(_ id: UInt64, armed: Bool) -> CursorState {
        CursorState(id: id, name: "cursor \(id)", triggerArmed: armed)
    }

    // MARK: - Observers

    func testEveryChangeObserverIsNotified() {
        let broker = TriggerBroker()
        var calls: [String] = []
        broker.addChangeObserver { calls.append("a") }
        broker.addChangeObserver { calls.append("b") }
        broker.notifyChange()
        XCTAssertEqual(calls.sorted(), ["a", "b"])
    }

    func testRemovedChangeObserverIsNotNotified() {
        let broker = TriggerBroker()
        var calls = 0
        let token = broker.addChangeObserver { calls += 1 }
        broker.removeChangeObserver(token)
        broker.notifyChange()
        XCTAssertEqual(calls, 0)
    }

    func testTriggerObserversReceiveTheState() {
        let broker = TriggerBroker()
        var received: [UInt64] = []
        broker.addTriggerObserver { received.append($0.id) }
        let token = broker.addTriggerObserver { received.append($0.id + 100) }
        broker.notifyTrigger(cursor(7, armed: false))
        XCTAssertEqual(received.sorted(), [7, 107])

        broker.removeTriggerObserver(token)
        received = []
        broker.notifyTrigger(cursor(8, armed: false))
        XCTAssertEqual(received, [8])
    }

    /// Change and trigger observers are separate registries.
    func testChangeAndTriggerRegistriesAreIndependent() {
        let broker = TriggerBroker()
        var changes = 0
        var triggers = 0
        broker.addChangeObserver { changes += 1 }
        broker.addTriggerObserver { _ in triggers += 1 }
        broker.notifyChange()
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(triggers, 0)
        broker.notifyTrigger(cursor(1, armed: false))
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(triggers, 1)
    }

    // MARK: - consumeArmed

    func testConsumeArmedDisarmsAndDeliversOnlyArmedCursors() {
        let broker = TriggerBroker()
        var disarmedDevices: [UInt64] = []
        var systemDisarms = 0
        let result = broker.consumeArmed(
            from: [cursor(0, armed: true), cursor(5, armed: false), cursor(9, armed: true)],
            disarmSystem: { systemDisarms += 1 },
            disarmDevice: { disarmedDevices.append($0) }
        )
        XCTAssertEqual(result.snapshot.map(\.id), [0, 5, 9])
        XCTAssertTrue(result.snapshot.allSatisfy { !$0.triggerArmed })
        XCTAssertEqual(result.triggers.map(\.id), [0, 9])
        XCTAssertTrue(result.triggers.allSatisfy { !$0.triggerArmed })
        XCTAssertEqual(systemDisarms, 1)
        XCTAssertEqual(disarmedDevices, [9])
    }

    /// Id 0 is the system cursor: disarmed through its own callback only.
    func testSystemCursorUsesSystemDisarm() {
        let broker = TriggerBroker()
        var deviceDisarms = 0
        var systemDisarms = 0
        _ = broker.consumeArmed(from: [cursor(0, armed: true)],
                                disarmSystem: { systemDisarms += 1 },
                                disarmDevice: { _ in deviceDisarms += 1 })
        XCTAssertEqual(systemDisarms, 1)
        XCTAssertEqual(deviceDisarms, 0)
    }

    func testNothingArmedChangesNothing() {
        let broker = TriggerBroker()
        var disarms = 0
        let cursors = [cursor(1, armed: false), cursor(2, armed: false)]
        let result = broker.consumeArmed(from: cursors,
                                         disarmSystem: { disarms += 1 },
                                         disarmDevice: { _ in disarms += 1 })
        XCTAssertEqual(result.snapshot.map(\.id), [1, 2])
        XCTAssertTrue(result.triggers.isEmpty)
        XCTAssertEqual(disarms, 0)
    }

    /// Consuming never notifies trigger observers itself: the facade does
    /// that afterwards, outside any access to its cursor array.
    func testConsumeArmedDoesNotNotifyObservers() {
        let broker = TriggerBroker()
        var triggers = 0
        broker.addTriggerObserver { _ in triggers += 1 }
        _ = broker.consumeArmed(from: [cursor(3, armed: true)], disarmSystem: {}, disarmDevice: { _ in })
        XCTAssertEqual(triggers, 0)
    }
}
