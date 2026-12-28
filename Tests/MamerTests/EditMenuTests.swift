import AppKit
import XCTest
@testable import mamer

@MainActor
final class EditMenuTests: XCTestCase {
    func testStandardShortcutsReachAFieldBeingEdited() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let field = NSTextField(string: "path")
        window.contentView = field
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())

        let menu = AppMainMenu.makeEditMenu()
        for (key, title) in ["x": "Cut", "c": "Copy", "v": "Paste", "a": "Select All"] {
            let item = try XCTUnwrap(menu.items.first { $0.keyEquivalent == key })
            XCTAssertEqual(item.title, title)
            XCTAssertEqual(item.keyEquivalentModifierMask, .command)
            XCTAssertNil(item.target, "sent to whatever is being edited")
            XCTAssertTrue(editor.responds(to: try XCTUnwrap(item.action)))
        }
        XCTAssertEqual(menu.items.filter { ["z", "Z"].contains($0.keyEquivalent) }.map(\.title), ["Undo", "Redo"])
    }
}
