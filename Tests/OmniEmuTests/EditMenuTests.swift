import AppKit
import XCTest
@testable import OmniEmu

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

@MainActor
final class LibraryAndViewMenuTests: XCTestCase {
    func testBackIsUnderLibraryAsInSafariAndCabinetModeUnderView() throws {
        let actions = AppMainMenu.Actions(
            target: self, showAbout: #selector(NSObject.description), checkForUpdates: #selector(NSObject.description), showPreferences: #selector(NSObject.description), toggleSindenMode: #selector(NSObject.description),
            rescanLibrary: #selector(NSObject.description), fetchMetadata: #selector(NSObject.description),
            fetchAllMetadata: #selector(NSObject.description), toggleTVLibrary: #selector(NSObject.description), toggleTVPads: #selector(NSObject.description), openDonationPage: #selector(NSObject.description)
        )
        let back = try XCTUnwrap(AppMainMenu.makeLibraryMenu(actions).items.first)
        XCTAssertEqual(back.action, #selector(LibraryViewController.goBack(_:)))
        XCTAssertEqual(back.keyEquivalent, "[")
        XCTAssertEqual(back.keyEquivalentModifierMask, .command)
        let view = AppMainMenu().makeViewMenu().items
        XCTAssertFalse(view.contains { $0.action == back.action })
        XCTAssertTrue(view.contains { $0.action == #selector(MainWindowController.toggleCabinet(_:)) })
    }
}

@MainActor
final class BackGestureTests: XCTestCase {
    private final class Navigation: BackNavigating {
        var canGoBack = true
        var steps = 0
        func goBack() { steps += 1 }
    }

    private func arrow(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags.union([.function, .numericPad]), timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{F702}", charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123
        ))
    }

    func testCommandLeftArrowGoesBackUnlessTextIsEdited() throws {
        let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let navigation = Navigation()
        window.backNavigation = navigation
        XCTAssertTrue(window.performKeyEquivalent(with: try arrow(.command)))
        XCTAssertEqual(navigation.steps, 1)
        _ = window.performKeyEquivalent(with: try arrow([]))
        _ = window.performKeyEquivalent(with: try arrow([.command, .shift]))
        navigation.canGoBack = false
        _ = window.performKeyEquivalent(with: try arrow(.command))
        XCTAssertEqual(navigation.steps, 1)

        navigation.canGoBack = true
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        window.contentView?.addSubview(field)
        window.makeFirstResponder(field)
        XCTAssertTrue(window.firstResponder is NSText)
        _ = window.performKeyEquivalent(with: try arrow(.command))
        XCTAssertEqual(navigation.steps, 1, "moves to the start of the line")
    }

    func testOnlyASwipeToTheRightGoesBack() {
        XCTAssertTrue(BackGesture.isBackSwipe(deltaX: 8, deltaY: 2))
        XCTAssertFalse(BackGesture.isBackSwipe(deltaX: -8, deltaY: 2))
        XCTAssertFalse(BackGesture.isBackSwipe(deltaX: 3, deltaY: -9))
        XCTAssertFalse(BackGesture.isBackSwipe(deltaX: 0, deltaY: 0))
    }

    func testAScrollNeverTurnsIntoASwipeHalfway() {
        var gesture = BackGesture()
        XCTAssertFalse(gesture.startsBackSwipe(phase: .began, deltaX: 0, deltaY: 0))
        XCTAssertTrue(gesture.startsBackSwipe(phase: .changed, deltaX: 5, deltaY: 1))
        XCTAssertFalse(gesture.startsBackSwipe(phase: .began, deltaX: 0, deltaY: 6))
        XCTAssertFalse(gesture.startsBackSwipe(phase: .changed, deltaX: 9, deltaY: 1))
        XCTAssertFalse(gesture.startsBackSwipe(phase: [], deltaX: 9, deltaY: 1), "coasting")
    }

    func testARowOfPicturesScrollsBackToItsStartFirst() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 50))
        let row = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 50))
        scroll.documentView = row
        XCTAssertFalse(BackGesture.canScrollLeft(row))
        scroll.contentView.scroll(to: NSPoint(x: 120, y: 0))
        XCTAssertTrue(BackGesture.canScrollLeft(row))
    }
}
