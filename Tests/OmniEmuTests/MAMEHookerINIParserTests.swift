import XCTest
@testable import OmniEmu

final class MAMEHookerINIParserTests: XCTestCase {
    func testParsesStartStopAndOutputRules() throws {
        let text = """
        ; opwolf.ini
        [General]
        MameStart=cmo1, cmw1 ZS
        MameStop=cmw1 ZX, cmc1

        [Output]
        P1_Gun_Recoil=cmw1 Z5|cmw1 Z4
        P1_Ammo=cmw1 Z%s%
        """
        let ini = try XCTUnwrap(MAMEHookerINIParser.parse(text))

        XCTAssertEqual(ini.startActions, ["cmo1", "cmw1 ZS"])
        XCTAssertEqual(ini.stopActions, ["cmw1 ZX", "cmc1"])

        let recoil = try XCTUnwrap(ini.outputs["p1_gun_recoil"])
        XCTAssertEqual(recoil.onZero, ["cmw1 Z5"])
        XCTAssertEqual(recoil.onOne, ["cmw1 Z4"])
        XCTAssertFalse(recoil.firesOnEveryChange)

        let ammo = try XCTUnwrap(ini.outputs["p1_ammo"])
        XCTAssertEqual(ammo.onOne, ["cmw1 Z%s%"])
        XCTAssertTrue(ammo.firesOnEveryChange)
    }

    func testCommentsAndBlankLinesSkipped() throws {
        let ini = try XCTUnwrap(MAMEHookerINIParser.parse("# comment\n; another\n\n[Output]\nP1_Damage=nul|cmw1 ZZ\n"))
        let damage = try XCTUnwrap(ini.outputs["p1_damage"])
        XCTAssertEqual(damage.onZero, [])
        XCTAssertEqual(damage.onOne, ["cmw1 ZZ"])
    }

    func testReturnsNilForUnrelatedText() {
        XCTAssertNil(MAMEHookerINIParser.parse("nothing here"))
    }
}
