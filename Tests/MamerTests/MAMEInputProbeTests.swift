import XCTest
@testable import mamer

final class MAMEInputProbeTests: XCTestCase {
    func testParserExtractsMouseJoystickAndLightgunLinesFromVerboseOutput() {
        let output = """
        Mouse: Start initialization
        Mouse: Using SDL 3.2+, found 4 mice
        Input: Adding mouse #1: Mouse (device id: Mouse (mouse 1))
        Mouse: Registered Mouse (SDL id 1)
        Input: Adding mouse #2: Mouse (device id: Mouse (mouse 2))
        Mouse: Registered Mouse (SDL id 324055232)
        Input: Adding mouse #3: Mouse (device id: Mouse (mouse 3))
        Mouse: Registered Mouse (SDL id 324056528)
        Input: Adding mouse #4: Mouse (device id: Mouse (mouse 4))
        Mouse: Registered Mouse (SDL id 324054080)
        Joystick: Start initialization
        Input: Adding joystick #1: joystick (device id: 030000005e0400001908000000010000)
        Input: Adding joystick #2: joystick (device id: 03000000790000000600000000000000)
        Joystick: End initialization
        Mouse: End initialization
        Lightgun: Start initialization (iohid)
        Input: Adding lightgun #1: Mamer Gun 1 (device id: Mamer Gun 1 Mouse)
        Input: Adding lightgun #2: Mamer Gun 2 (device id: Mamer Gun 2 Mouse)
        Lightgun: End initialization
        """

        let devices = MAMEInputListParser.parse(output)

        let mice = MAMEInputListParser.devices(devices, of: .mouse)
        XCTAssertEqual(mice.count, 4)
        XCTAssertEqual(mice[0].index, 1)
        XCTAssertEqual(mice[0].name, "Mouse (device id: Mouse (mouse 1))")
        XCTAssertEqual(mice[3].index, 4)

        let joysticks = MAMEInputListParser.devices(devices, of: .joystick)
        XCTAssertEqual(joysticks.count, 2)
        XCTAssertEqual(joysticks[0].index, 1)
        XCTAssertEqual(joysticks[1].index, 2)
        XCTAssertEqual(joysticks[1].name, "joystick (device id: 03000000790000000600000000000000)")

        // IOHID lightgun devices parse as their own kind, in MAME's order.
        let lightguns = MAMEInputListParser.devices(devices, of: .lightgun)
        XCTAssertEqual(lightguns.count, 2)
        XCTAssertEqual(lightguns[0].index, 1)
        XCTAssertEqual(lightguns[0].name, "Mamer Gun 1 (device id: Mamer Gun 1 Mouse)")
        XCTAssertEqual(lightguns[1].index, 2)
        XCTAssertEqual(lightguns[1].name, "Mamer Gun 2 (device id: Mamer Gun 2 Mouse)")
    }

    func testParserIgnoresGarbageAndNonDeviceLines() {
        let devices = MAMEInputListParser.parse("""
        Initializing...
        Input: Adding keyboard #1: System keyboard (device id: System keyboard)
        some random line
        Input: Adding mouse #2: Mouse (device id: Mouse (mouse 2))
        """)
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices[0].kind, .mouse)
        XCTAssertEqual(devices[0].index, 2)
    }

    func testParserHandlesEmptyAndMalformedIndexes() {
        XCTAssertTrue(MAMEInputListParser.parse("").isEmpty)
        XCTAssertTrue(MAMEInputListParser.parse("Input: Adding mouse #x: Mouse").isEmpty)
        XCTAssertTrue(MAMEInputListParser.parse("Input: Adding mouse #3").isEmpty)
        XCTAssertTrue(MAMEInputListParser.parse("Input: Adding tablet #1: whatever").isEmpty)
    }
}
