import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class FilterSidebarMenuTests: XCTestCase {
    private func buttons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons(in: $0) }
    }

    func testOnlyConsoleRowsOfferAScan() throws {
        let sidebar = FilterSidebarView()
        var scanned: [String] = []
        sidebar.onScanConsole = { scanned.append($0) }
        sidebar.reload(facets: [
            FilterFacet(name: .console, title: "Console", options: [.init(id: "psx", title: "PlayStation", count: 2)]),
            FilterFacet(name: .genre, title: "Genre", options: [.init(id: "Racing", title: "Racing", count: 1)]),
        ])
        let rows = buttons(in: sidebar)
        let menu = try XCTUnwrap(rows.first { $0.title == "PlayStation" }?.menu)
        XCTAssertEqual(menu.items.map(\.title), ["Scan PlayStation Games"])
        XCTAssertTrue(menu === rows.first { $0.title == "PlayStation" }?.superview?.menu, "the whole row answers a right click")
        XCTAssertNil(rows.first { $0.title == "Racing" }?.menu)

        menu.performActionForItem(at: 0)

        XCTAssertEqual(scanned, ["psx"])
    }
}
