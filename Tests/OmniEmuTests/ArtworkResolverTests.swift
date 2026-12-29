import XCTest
@testable import OmniEmu

final class ArtworkResolverTests: XCTestCase {
    /// Minimal in-memory FileSystem with a fake directory layout.
    private final class FakeFS: FileSystem, @unchecked Sendable {
        private var files: Set<String> = []
        private var dirs: Set<String> = []
        private var data: [String: Data] = [:]

        func addFile(_ path: String) { files.insert(path) }
        func addDir(_ path: String) { dirs.insert(path) }

        func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
            if files.contains(path) {
                isDirectory?.pointee = false
                return true
            }
            if dirs.contains(path) {
                isDirectory?.pointee = true
                return true
            }
            return false
        }

        func isExecutableFile(atPath path: String) -> Bool { false }

        func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
            let prefix = url.path.hasSuffix("/") ? url.path : url.path + "/"
            return files
                .filter { $0.hasPrefix(prefix) && $0 != prefix }
                .map { URL(fileURLWithPath: $0) }
                .sorted { $0.path < $1.path }
        }

        func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
            dirs.insert(url.path)
        }

        func removeItem(at url: URL) throws {
            files.remove(url.path)
        }

        func readData(from url: URL) throws -> Data {
            data[url.path] ?? Data()
        }

        func writeData(_ newData: Data, to url: URL, options: Data.WritingOptions) throws {
            data[url.path] = newData
            files.insert(url.path)
        }
    }

    private func makeResolver(_ fs: FakeFS, artworkDirs: [String: [String]] = ["mame": ["/art"]]) -> ArtworkResolver {
        ArtworkResolver(
            artworkDirectories: artworkDirs,
            paths: AppPaths(
                supportDirectory: URL(fileURLWithPath: "/tmp/support"),
                cacheDirectory: URL(fileURLWithPath: "/tmp/cache")
            ),
            fs: fs
        )
    }

    func testFoldersNamedBySetServeEmulatorsThatPutTheConsoleFirst() {
        let fs = FakeFS()
        fs.addFile("/art/pacman.png")
        fs.addFile("/art/hotd.png")
        let resolver = makeResolver(fs, artworkDirs: ["libretro": ["/art"]])
        XCTAssertEqual(resolver.url(emulatorID: "libretro", shortName: "arcade/pacman")?.path, "/art/pacman.png")
        XCTAssertEqual(
            resolver.url(emulatorID: "libretro", shortName: "arcade/hotdo", parentShortName: "hotd")?.path, "/art/hotd.png",
            "a clone shows its parent's"
        )
    }

    func testFlatFileInConfiguredDirectory() {
        let fs = FakeFS()
        fs.addFile("/art/pacman.png")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "pacman")?.path,
            "/art/pacman.png"
        )
    }

    func testFindsArtworkInMAMESnapSubdirectory() {
        let fs = FakeFS()
        fs.addDir("/art")
        fs.addDir("/art/snap")
        fs.addFile("/art/snap/pacman.png")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "pacman")?.path,
            "/art/snap/pacman.png"
        )
    }

    func testFindsArtworkInTitlesSubdirectory() {
        let fs = FakeFS()
        fs.addDir("/art")
        fs.addDir("/art/titles")
        fs.addFile("/art/titles/galaga.png")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "galaga")?.path,
            "/art/titles/galaga.png"
        )
    }

    func testFindsJpgVariant() {
        let fs = FakeFS()
        fs.addFile("/art/opwolf.jpg")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "opwolf")?.path,
            "/art/opwolf.jpg"
        )
    }

    func testCloneFallsBackToParentArtwork() {
        let fs = FakeFS()
        fs.addDir("/art/snap")
        fs.addFile("/art/snap/pacman.png")
        let resolver = makeResolver(fs)

        // "puckman" is a clone of "pacman" and has no artwork of its own.
        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman")?.path,
            "/art/snap/pacman.png"
        )
    }

    func testOwnArtworkWinsOverParent() {
        let fs = FakeFS()
        fs.addFile("/art/pacman.png")
        fs.addFile("/art/puckman.png")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman")?.path,
            "/art/puckman.png"
        )
    }

    func testNumberedFolderConventionStillWorks() {
        let fs = FakeFS()
        fs.addDir("/art/pacman")
        fs.addFile("/art/pacman/0000.png")
        let resolver = makeResolver(fs)

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "pacman")?.path,
            "/art/pacman/0000.png"
        )
    }

    func testMissingArtworkReturnsNil() {
        let resolver = makeResolver(FakeFS())
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "doesnotexist"))
    }

    // MARK: - Invalidation

    /// Regression: lookups cache under a key that includes the parent
    /// fallback, but invalidation removed a key without it, so it never
    /// matched and new artwork stayed invisible until relaunch.
    func testInvalidateDropsCachedMissForPlainLookup() {
        let fs = FakeFS()
        let resolver = makeResolver(fs)
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "pacman"))

        fs.addFile("/art/pacman.png")
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "pacman"), "the miss stays cached until invalidated")
        resolver.invalidate(emulatorID: "mame", shortName: "pacman")

        XCTAssertEqual(resolver.url(emulatorID: "mame", shortName: "pacman")?.path, "/art/pacman.png")
    }

    func testInvalidateDropsCachedMissForLookupWithParent() {
        let fs = FakeFS()
        let resolver = makeResolver(fs)
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman"))

        fs.addFile("/art/puckman.png")
        resolver.invalidate(emulatorID: "mame", shortName: "puckman")

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman")?.path,
            "/art/puckman.png"
        )
    }

    func testInvalidatingParentRefreshesCloneLookup() {
        let fs = FakeFS()
        let resolver = makeResolver(fs)
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman"))

        fs.addFile("/art/pacman.png")
        resolver.invalidate(emulatorID: "mame", shortName: "pacman")

        XCTAssertEqual(
            resolver.url(emulatorID: "mame", shortName: "puckman", parentShortName: "pacman")?.path,
            "/art/pacman.png",
            "a clone falls back to its parent, so new parent artwork must reach it"
        )
    }

    func testInvalidateLeavesOtherGamesCached() {
        let fs = FakeFS()
        let resolver = makeResolver(fs, artworkDirs: ["mame": ["/art"], "pcsx2": ["/art"]])
        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "galaga"))
        XCTAssertNil(resolver.url(emulatorID: "pcsx2", shortName: "pacman"))

        fs.addFile("/art/galaga.png")
        fs.addFile("/art/pacman.png")
        resolver.invalidate(emulatorID: "mame", shortName: "pacman")

        XCTAssertNil(resolver.url(emulatorID: "mame", shortName: "galaga"), "another game's entry is untouched")
        XCTAssertNil(resolver.url(emulatorID: "pcsx2", shortName: "pacman"), "another emulator's entry is untouched")
    }
}
