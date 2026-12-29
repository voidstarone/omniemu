import XCTest
@testable import OmniEmu

final class ParamSFOReaderTests: XCTestCase {
    func testReadsTitleTitleIDAndCategory() {
        let parsed = ParamSFOReader.read(ParamSFOBuilder.game(title: "TIME CRISIS 4", titleID: "BLUS30483", category: "DG"))
        XCTAssertEqual(parsed, ParamSFOData(title: "TIME CRISIS 4", titleID: "BLUS30483", category: "DG"))
    }

    func testMissingStringsReadAsNilFields() {
        let parsed = ParamSFOReader.read(ParamSFOBuilder.game(title: nil, titleID: nil, category: nil))
        XCTAssertEqual(parsed, ParamSFOData())
    }

    /// Regression: the value offset is the entry's last field (0x0C), not
    /// its max length (0x08). Reading the max length as the offset pointed
    /// TITLE into the long LICENSE text that precedes it in real files,
    /// so "The Shoot" listed as "Inment System".
    func testTitleAfterLongLicenseUsesTheDataOffsetNotTheMaxLength() {
        let licence = "Library programs (c)Sony Computer Entertainment Inc. Licensed for play on the PLAYSTATION 3 Computer Entertainment System or authorized PLAYSTATION 3 format systems."
        let data = ParamSFOBuilder.build([
            .init(key: "CATEGORY", value: "DG", maxLength: 4),
            .init(key: "LICENSE", value: licence, maxLength: 0x200),
            .init(key: "TITLE", value: "The Shoot", maxLength: 0x80),
            .init(key: "TITLE_ID", value: "BCES00838", maxLength: 0x10),
        ])

        let parsed = ParamSFOReader.read(data)

        XCTAssertEqual(parsed?.title, "The Shoot")
        XCTAssertEqual(parsed?.titleID, "BCES00838")
        XCTAssertEqual(parsed?.category, "DG")
    }

    func testRejectsNonSFOData() {
        XCTAssertNil(ParamSFOReader.read(Data([0x41, 0x42, 0x43, 0x44])))
        XCTAssertNil(ParamSFOReader.read(Data()))
    }
}
