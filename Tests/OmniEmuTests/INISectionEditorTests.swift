import XCTest
@testable import OmniEmu

final class INISectionEditorTests: XCTestCase {
    private let sample = """
    ; comment kept
    [Pad1]
    Type = DualShock2

    [USB1]
    Type = None

    [USB2]
    Type = None
    """

    func testBodyReturnsSectionLinesWithoutTrailingBlanks() {
        XCTAssertEqual(INISectionEditor.body(ofSection: "USB1", in: sample), ["Type = None"])
        XCTAssertNil(INISectionEditor.body(ofSection: "Missing", in: sample))
    }

    func testReplaceKeepsOtherSectionsAndSpacing() {
        let text = INISectionEditor.replacingSection("USB1", body: ["Type = guncon2", "guncon2_Trigger = SDL-8/FaceSouth"], in: sample)
        XCTAssertEqual(text, """
        ; comment kept
        [Pad1]
        Type = DualShock2

        [USB1]
        Type = guncon2
        guncon2_Trigger = SDL-8/FaceSouth

        [USB2]
        Type = None
        """)
    }

    func testReplaceLastSectionAndAppendMissing() {
        var text = INISectionEditor.replacingSection("USB2", body: ["Type = guncon2"], in: sample)
        // `sample` has no trailing newline, and an edit does not add one.
        XCTAssertTrue(text.hasSuffix("[USB2]\nType = guncon2"))
        text = INISectionEditor.replacingSection("New", body: ["A = 1"], in: text)
        XCTAssertTrue(text.hasSuffix("[USB2]\nType = guncon2\n\n[New]\nA = 1"))
    }

    func testReplaceIntoEmptyDocument() {
        XCTAssertEqual(INISectionEditor.replacingSection("USB1", body: ["Type = None"], in: ""), "[USB1]\nType = None\n")
    }

    // MARK: - Layout preservation

    func testTrailingNewlineIsKeptWhenPresent() {
        let text = INISectionEditor.replacingSection("USB2", body: ["Type = guncon2"], in: sample + "\n")
        XCTAssertTrue(text.hasSuffix("[USB2]\nType = guncon2\n"))
        XCTAssertFalse(text.hasSuffix("\n\n"))
    }

    func testCRLFDocumentStaysCRLF() {
        let crlf = "; comment kept\r\n[USB1]\r\nType = None\r\n\r\n[UI]\r\nTheme = dark\r\n"
        let text = INISectionEditor.replacingSection("USB1", body: ["Type = guncon2"], in: crlf)
        XCTAssertEqual(text, "; comment kept\r\n[USB1]\r\nType = guncon2\r\n\r\n[UI]\r\nTheme = dark\r\n")
        XCTAssertFalse(text.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "no bare LF may remain")
    }

    func testCRLFDocumentAppendsMissingSectionWithCRLF() {
        let crlf = "[UI]\r\nTheme = dark\r\n"
        let text = INISectionEditor.replacingSection("USB1", body: ["Type = guncon2"], in: crlf)
        XCTAssertEqual(text, "[UI]\r\nTheme = dark\r\n\r\n[USB1]\r\nType = guncon2\r\n")
    }

    func testCRLFDocumentWithoutTrailingNewlineGainsNone() {
        let crlf = "[USB1]\r\nType = None"
        let text = INISectionEditor.replacingSection("USB1", body: ["Type = guncon2"], in: crlf)
        XCTAssertEqual(text, "[USB1]\r\nType = guncon2")
    }

    func testBodyOfCRLFDocumentHasNoCarriageReturns() {
        let crlf = "[USB1]\r\nType = None\r\n"
        XCTAssertEqual(INISectionEditor.body(ofSection: "USB1", in: crlf), ["Type = None"])
    }
}
