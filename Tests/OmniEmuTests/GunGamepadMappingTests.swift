import XCTest
@testable import OmniEmu

@MainActor
final class GunGamepadMappingTests: XCTestCase {
    func testMappingCarriesGuidNameAndBindings() {
        let line = GunGamepadMapping.sdlMapping(slot: 1)
        XCTAssertTrue(line.hasPrefix("0300fa81830400001160000000020000,OmniEmu Gun 1 Stick,platform:macOS,"))
        XCTAssertTrue(line.contains("a:b0,b:b1,x:b2,y:b3,back:b4,start:b5"))
        XCTAssertTrue(line.contains("dpup:b8,dpdown:b9,dpright:b10,dpleft:b11"))
        XCTAssertTrue(line.contains("leftx:a0,lefty:a1,rightx:a2,righty:a3"))
    }

    func testMappingMatchesDuckStationGuidFormula() {
        for slot in 1...2 {
            let line = GunGamepadMapping.sdlMapping(slot: slot)
            XCTAssertTrue(line.hasPrefix(GunSDLIdentity.stickGuid(slot: slot) + ",OmniEmu Gun \(slot) Stick"))
        }
    }

    func testControllerConfigHasBothSlots() {
        let config = GunGamepadMapping.controllerConfig
        let lines = config.split(separator: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[0].hasPrefix("0300fa81830400001160000000020000,"))
        XCTAssertTrue(lines[1].hasPrefix("0300c981830400001260000000020000,"))
        XCTAssertTrue(lines[2].hasPrefix(GunSDLIdentity.padGuid(slot: 1) + ",RS3 Reaper P1,"))
        XCTAssertTrue(lines[3].hasPrefix(GunSDLIdentity.padGuid(slot: 2) + ",RS3 Reaper P2,"))
    }

    func testPadMappingSharesStickLayout() {
        let stick = GunGamepadMapping.sdlMapping(slot: 1)
        let pad = GunGamepadMapping.padMapping(slot: 1)
        XCTAssertEqual(
            stick.split(separator: ",").dropFirst(3),
            pad.split(separator: ",").dropFirst(3)
        )
    }

    func testGamepadEnvironmentDisablesHidapiXbox360UnlessSet() {
        XCTAssertEqual(ProcessGameLauncher.gamepadEnvironment(base: [:])["SDL_JOYSTICK_HIDAPI_XBOX_360"], "0")
        let kept = ProcessGameLauncher.gamepadEnvironment(base: ["SDL_JOYSTICK_HIDAPI_XBOX_360": "1"])
        XCTAssertEqual(kept["SDL_JOYSTICK_HIDAPI_XBOX_360"], "1")
    }

    func testGamepadEnvironmentAppendsToExistingConfig() {
        let environment = ProcessGameLauncher.gamepadEnvironment(base: [
            "SDL_GAMECONTROLLERCONFIG": "some-guid,Existing Pad,a:b0,",
            "KEEP": "yes",
        ])
        XCTAssertEqual(environment["KEEP"], "yes")
        XCTAssertEqual(
            environment["SDL_GAMECONTROLLERCONFIG"],
            "some-guid,Existing Pad,a:b0,\n" + GunGamepadMapping.controllerConfig
        )
    }

    func testGamepadEnvironmentSetsConfigWhenAbsent() {
        let environment = ProcessGameLauncher.gamepadEnvironment(base: ["KEEP": "yes"])
        XCTAssertEqual(environment["KEEP"], "yes")
        XCTAssertEqual(environment["SDL_GAMECONTROLLERCONFIG"], GunGamepadMapping.controllerConfig)
    }

    func testGamepadEnvironmentKeepsTheInheritedOne() {
        let environment = ProcessGameLauncher.gamepadEnvironment(base: ["PATH": "/usr/bin:/bin"])
        XCTAssertEqual(environment["SDL_GAMECONTROLLERCONFIG"], GunGamepadMapping.controllerConfig)
        // The inherited environment still passes through.
        XCTAssertEqual(environment["PATH"], "/usr/bin:/bin")
    }
}
