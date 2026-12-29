import XCTest
@testable import OmniEmu

final class MAMEListXMLParserTests: XCTestCase {
    private func machines(_ xml: String) -> [MachineMetadata]? {
        MAMEListXMLParser.parseMachines(from: Data(xml.utf8))
    }

    func testParsesMachineFieldsAndSkipsDevices() throws {
        let list = try XCTUnwrap(machines("""
        <mame>
        <machine name="zebra" sourcefile="a.cpp" cloneof="alpha" runnable="no">
          <description>Zebra</description><year>1990</year><manufacturer>Acme</manufacturer>
          <input players="4" buttons="2"><control type="joy" ways="8" buttons="3"/><control type="lightgun"/></input>
        </machine>
        <machine name="alpha" isbios="yes"><description>Alpha</description></machine>
        <machine name="dev" isdevice="yes"><description>Device</description></machine>
        </mame>
        """))
        XCTAssertEqual(list.map(\.name), ["alpha", "zebra"], "name-sorted, devices skipped")
        let zebra = list[1]
        XCTAssertEqual(zebra.description, "Zebra")
        XCTAssertEqual(zebra.year, "1990")
        XCTAssertEqual(zebra.manufacturer, "Acme")
        XCTAssertEqual(zebra.cloneOf, "alpha")
        XCTAssertFalse(zebra.runnable)
        XCTAssertTrue(zebra.lightgun)
        XCTAssertEqual(zebra.controls, ["joy8way", "lightgun"])
        XCTAssertEqual(zebra.buttons, 3)
        XCTAssertEqual(zebra.players, 4)
        XCTAssertTrue(list[0].isBios)
        XCTAssertNil(list[0].players, "a machine without inputs has no count, not the previous machine's")
    }

    func testTruncatedDocumentIsNilNotPartial() {
        XCTAssertNil(machines("<mame><machine name=\"a\"><description>A</description></machine><machine name=\"b\">"))
    }

    func testParsesSoftware() throws {
        let list = try XCTUnwrap(MAMEListXMLParser.parseSoftware(from: Data("""
        <softwarelists><softwarelist name="x">
        <software name="b" cloneof="a"><description>B</description><year>1991</year><publisher>P</publisher></software>
        <software name="a"><description>A</description></software>
        </softwarelist></softwarelists>
        """.utf8)))
        XCTAssertEqual(list.map(\.name), ["a", "b"])
        XCTAssertEqual(list[1].publisher, "P")
        XCTAssertEqual(list[1].cloneOf, "a")
        XCTAssertNil(list[0].year)
    }
}
