import XCTest
@testable import mamer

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
        XCTAssertTrue(text.hasSuffix("[USB2]\nType = guncon2\n"))
        text = INISectionEditor.replacingSection("New", body: ["A = 1"], in: text)
        XCTAssertTrue(text.hasSuffix("[USB2]\nType = guncon2\n\n[New]\nA = 1\n"))
    }

    func testReplaceIntoEmptyDocument() {
        XCTAssertEqual(INISectionEditor.replacingSection("USB1", body: ["Type = None"], in: ""), "[USB1]\nType = None\n")
    }
}
