import FileAccess
import XCTest

final class DirectoryListingTests: XCTestCase {
    /// The dot files macOS leaves on network shares are no games.
    func testHiddenNamesAreLeftOutOnlyWhenAsked() throws {
        let folder = try scratchFolder()
        for name in ["Game.iso", ".Game.iso", ".DS_Store"] {
            try RealDisk.files.put("x", at: folder.appendingPathComponent(name))
        }
        try RealDisk.files.createDirectory(at: folder.appendingPathComponent("Disc"), withIntermediateDirectories: true)
        func names(_ options: FileManager.DirectoryEnumerationOptions) throws -> Set<String> {
            Set(try RealDisk.files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: options).map(\.lastPathComponent))
        }
        XCTAssertEqual(try names(.skipsHiddenFiles), ["Game.iso", "Disc"])
        XCTAssertEqual(try names([]), ["Game.iso", ".Game.iso", ".DS_Store", "Disc"])
    }
}
