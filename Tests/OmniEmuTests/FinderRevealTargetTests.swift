import XCTest
@testable import OmniEmu

final class FinderRevealTargetTests: XCTestCase {
    private func target(_ path: String, existing: Set<String>) -> String? {
        FinderRevealTarget.url(for: URL(fileURLWithPath: path)) { existing.contains($0) }?.path
    }

    func testSelectsTheFileWhenItExists() {
        XCTAssertEqual(target("/Volumes/media/ps3/Wet.iso", existing: ["/Volumes/media/ps3/Wet.iso", "/Volumes/media/ps3"]), "/Volumes/media/ps3/Wet.iso")
    }

    func testFallsBackToTheNearestFolderStillThere() {
        XCTAssertEqual(target("/Volumes/media/ps3/gone/Wet.iso", existing: ["/Volumes/media/ps3", "/Volumes/media"]), "/Volumes/media/ps3")
        XCTAssertEqual(target("/Users/me/roms/a/b.zip", existing: ["/Users/me", "/Users"]), "/Users/me")
    }

    func testADisconnectedVolumeHasNothingToShow() {
        XCTAssertNil(target("/Volumes/media/ps3/Wet.iso", existing: ["/Volumes", "/"]))
    }

    func testNeverTheRootOfTheDisk() {
        XCTAssertNil(target("/nowhere/file.iso", existing: ["/"]))
    }
}
