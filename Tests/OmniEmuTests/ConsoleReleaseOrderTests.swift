import XCTest
@testable import OmniEmu

final class ConsoleReleaseOrderTests: XCTestCase {
    func testEveryCatalogConsoleHasAReleaseYearInOrder() {
        let releases = ConsoleCatalog.releases
        XCTAssertEqual(Set(releases.map(\.key)), Set(ConsoleCatalog.all.map(\.key)))
        XCTAssertEqual(Set(releases.map(\.key)).count, releases.count, "no console listed twice")
        XCTAssertEqual(releases.map(\.year), releases.map(\.year).sorted())
        XCTAssertEqual(ConsoleCatalog.all.map(\.key), releases.map(\.key))
    }

    func testUnknownConsolesKeepTheirOrderAfterTheKnownOnes() {
        XCTAssertEqual(
            ConsoleCatalog.oldestFirst(["zx", "coco", "psx", "dos"], key: { $0 }),
            ["dos", "psx", "zx", "coco"]
        )
    }
}
