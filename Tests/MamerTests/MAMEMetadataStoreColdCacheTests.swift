import XCTest
@testable import mamer

/// Regression: `runMAME` opened its output with `FileHandle(forWritingTo:)`
/// without creating the file first, so every `-listxml` / `-listsoftware`
/// failed while the cache was cold.
final class MAMEMetadataStoreColdCacheTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("MamerMetadataTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    /// A stand-in MAME: a shell script that prints `xml` and exits with
    /// `status`, whatever arguments it gets.
    private func makeFakeMAME(printing xml: String, status: Int = 0) throws -> String {
        let script = root.appendingPathComponent("fake-mame.sh")
        let body = "#!/bin/sh\ncat <<'MAMER_EOF'\n\(xml)\nMAMER_EOF\nexit \(status)\n"
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script.path
    }

    private let softwareXML = """
        <?xml version="1.0"?>
        <softwarelists>
        <softwarelist name="megadriv" description="Sega Mega Drive cartridges">
        <software name="sonic">
        <description>Sonic The Hedgehog</description>
        <year>1991</year>
        <publisher>Sega</publisher>
        </software>
        </softwarelist>
        </softwarelists>
        """

    private func xmlFiles(in directory: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".xml") }
    }

    func testSoftwareListLoadsIntoColdCacheDirectory() throws {
        let executable = try makeFakeMAME(printing: softwareXML)
        // Neither the cache directory nor the output file exists yet.
        let cache = root.appendingPathComponent("Cache", isDirectory: true)

        let software = MAMEMetadataStore.loadSoftwareSync(
            executable: executable,
            machine: "megadriv",
            version: "0.test",
            cacheDirectory: cache,
            fs: DefaultFileSystem()
        )

        XCTAssertEqual(software["sonic"]?.description, "Sonic The Hedgehog")
        XCTAssertEqual(software["sonic"]?.year, "1991")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: cache.appendingPathComponent("software-0.test-megadriv-v2.json").path),
            "the parsed list must be cached"
        )
        XCTAssertEqual(xmlFiles(in: cache), [], "the raw dump is removed after parsing")
    }

    func testFailedLaunchLeavesNoOutputFile() {
        let cache = root.appendingPathComponent("Cache", isDirectory: true)

        let software = MAMEMetadataStore.loadSoftwareSync(
            executable: root.appendingPathComponent("no-such-mame").path,
            machine: "megadriv",
            version: "0.test",
            cacheDirectory: cache,
            fs: DefaultFileSystem()
        )

        XCTAssertTrue(software.isEmpty)
        XCTAssertEqual(xmlFiles(in: cache), [], "a failed launch must not leave an empty dump behind")
    }

    func testFailingMAMELeavesNoOutputFile() throws {
        let executable = try makeFakeMAME(printing: softwareXML, status: 1)
        let cache = root.appendingPathComponent("Cache", isDirectory: true)

        let software = MAMEMetadataStore.loadSoftwareSync(
            executable: executable,
            machine: "megadriv",
            version: "0.test",
            cacheDirectory: cache,
            fs: DefaultFileSystem()
        )

        XCTAssertTrue(software.isEmpty)
        XCTAssertEqual(xmlFiles(in: cache), [])
    }
}
