import XCTest
@testable import mamer

final class MAMECoinScriptTests: XCTestCase {
    func testScriptCarriesTheCreditCountAndBootDelay() {
        let script = MAMECoinScript.contents(credits: 4, bootDelay: 7.5)
        XCTAssertTrue(script.contains("local credits = 4\n"))
        XCTAssertTrue(script.contains("local boot_delay = 7.5\n"))
    }

    func testScriptPulsesTheCoinOneInput() {
        let script = MAMECoinScript.contents(credits: 1)
        XCTAssertTrue(script.contains("token_to_input_type(\"COIN1\")"))
        XCTAssertTrue(script.contains("coin:set_value(1)"))
        XCTAssertTrue(script.contains("coin:set_value(0)"))
        XCTAssertTrue(script.contains("emu.add_machine_frame_notifier"))
    }

    func testNegativeCreditsClampToZero() {
        XCTAssertTrue(MAMECoinScript.contents(credits: -2).contains("local credits = 0\n"))
    }

    func testWritePutsTheScriptInTheTemporaryDirectory() throws {
        let fs = FakeFS()
        let url = try XCTUnwrap(MAMECoinScript.write(credits: 3, fileSystem: fs))
        XCTAssertEqual(
            url.path,
            fs.temporaryDirectory
                .appendingPathComponent(MAMECoinScript.directoryName, isDirectory: true)
                .appendingPathComponent(MAMECoinScript.fileName).path
        )
        XCTAssertEqual(fs.string(atPath: url.path), MAMECoinScript.contents(credits: 3))
    }
}
