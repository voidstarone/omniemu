@testable import LibretroPlayerLib
import XCTest

@MainActor
final class DiscChangerTests: XCTestCase {
    private final class FakeDrive: DiscDriving {
        private(set) var log: [String] = []
        func open() { log.append("open") }
        func replaceDisc(with file: URL) -> Bool {
            log.append(file.lastPathComponent)
            return file.lastPathComponent != "bad"
        }
        func close() { log.append("close") }
    }

    private let drive = FakeDrive()

    private func makeChanger() throws -> DiscChanger {
        try XCTUnwrap(DiscChanger(
            drive: drive, files: [1: URL(fileURLWithPath: "/g/one"), 2: URL(fileURLWithPath: "/g/two"), 3: URL(fileURLWithPath: "/g/bad")],
            current: 1
        ))
    }

    func testTheDriveStaysOpenForAWhile() throws {
        let changer = try makeChanger()
        var changes: [Int] = []
        changer.onChange = { changes.append($0) }
        changer.insert(1)
        XCTAssertEqual(drive.log, [], "it is in already")
        changer.insert(2)
        for _ in 1 ..< DiscChanger.openFrames { changer.frameRan() }
        XCTAssertEqual(drive.log, ["open"])
        changer.frameRan()
        changer.frameRan()
        XCTAssertEqual(drive.log, ["open", "two", "close"])
        XCTAssertEqual(changes, [2])
        XCTAssertEqual(changer.current, 2)
    }

    func testAnUnreadableDiscLeavesTheOldOneIn() throws {
        let changer = try makeChanger()
        var failed: [Int] = []
        changer.onFailure = { failed.append($0) }
        changer.insert(3)
        changer.settle()
        XCTAssertEqual(drive.log, ["open", "bad", "close"])
        XCTAssertEqual(failed, [3])
        XCTAssertEqual(changer.current, 1)
        XCTAssertThrowsError(try changer.have(3))
    }

    func testAStateHasItsDiscAtOnce() throws {
        let changer = try makeChanger()
        try changer.have(1)
        XCTAssertEqual(drive.log, [])
        try changer.have(2)
        XCTAssertEqual(drive.log, ["open", "two", "close"])
    }

    func testAGameOnOneDiscHasNothingToChange() {
        XCTAssertNil(DiscChanger(drive: drive, files: [1: URL(fileURLWithPath: "/g/one")], current: 1))
        XCTAssertNil(DiscChanger(drive: nil, files: [1: URL(fileURLWithPath: "/a"), 2: URL(fileURLWithPath: "/b")], current: 1))
    }
}
