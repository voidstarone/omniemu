import CryptoKit
import XCTest
@testable import OmniEmu

/// With made-up keys: the real ones are not ours to keep here.
final class ConsoleKeysTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    private let console = Data(0 ..< 16), disc = Data(16 ..< 32), otherDisc = Data(32 ..< 48)
    private let installed = URL(fileURLWithPath: "/system/cemu/keys.txt", isDirectory: false)
    private lazy var store = LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/system", isDirectory: true), files: fs)

    private func hex(_ key: Data) -> String { key.map { String(format: "%02X", $0) }.joined() }

    private func write(_ path: String, _ data: Data) throws -> URL {
        let url = URL(fileURLWithPath: path, isDirectory: false)
        try fs.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(data, to: url, options: [])
        return url
    }

    private func write(_ path: String, _ text: String) throws -> URL { try write(path, Data(text.utf8)) }

    private func system(_ key: String = "wiiu") throws -> LibretroSystem {
        var system = try XCTUnwrap(LibretroSystem.system(forConsoleKey: key))
        let hash = SHA256.hash(data: console).map { String(format: "%02x", $0) }.joined()
        system.firmware = system.firmware.map {
            $0.isKeyList ? LibretroFirmware(fileName: $0.fileName, keyWithHash: hash, dumpSize: 1024) : $0
        }
        return system
    }

    private func installedKeys() throws -> [Data] { ConsoleKeyList(text: try fs.readData(from: installed)).keys }

    func testReadsKeysHoweverTheyAreWritten() {
        let spaced = console.map { String(format: "%02x", $0) }.joined(separator: " ")
        let code = disc.map { String(format: "0x%02X", $0) }.joined(separator: ", ")
        let text = "# keys\r\n\(spaced) # the console's\n\ndisc = \(code)\n\(hex(console))\nnot a key\n0123\n\(hex(otherDisc))00\n"
        XCTAssertEqual(ConsoleKeyList(text: Data(text.utf8)).keys, [console, disc])
        XCTAssertEqual(ConsoleKeyList(text: Data([0xFF, 0x00, 0xFE])).keys, [])
        let values = console.map { String(format: "0x%02X,", $0) }.joined(separator: " ")
        XCTAssertEqual(ConsoleKeyList(text: Data(values.utf8)).keys, [console], "as source code lists it, on one line")
        XCTAssertEqual(ConsoleKeyList(dump: Data(count: 3), keyWithHash: "").keys, [], "shorter than a key")
    }

    func testOnlyTheRightKeyCounts() throws {
        let system = try system()
        XCTAssertFalse(store.add([try write("/mine/keys.txt", hex(disc))], for: system))
        XCTAssertFalse(store.isReady(system))
        XCTAssertTrue(store.add([try write("/mine/any name.txt", hex(console))], for: system))
        XCTAssertTrue(store.isReady(system))
        XCTAssertEqual(try installedKeys(), [console])
    }

    func testAListTheCoreMadeIsNotTheUsers() throws {
        let system = try system()
        _ = try write(installed.path, "# this file contains keys\r\n")
        XCTAssertFalse(store.isReady(system))
        XCTAssertTrue(store.add([try write("/mine/keys.txt", hex(console))], for: system))
        XCTAssertTrue(store.isReady(system))
    }

    func testDiscKeysAreAddedToTheOthers() throws {
        let system = try system()
        XCTAssertTrue(store.add([try write("/mine/keys.txt", "\(hex(console))\n\(hex(disc))")], for: system))
        XCTAssertTrue(store.add([try write("/mine/more.txt", hex(otherDisc))], for: system))
        XCTAssertEqual(try installedKeys(), [console, disc, otherDisc])
        XCTAssertFalse(store.add([try write("/mine/notes.txt", "hello")], for: system))
        XCTAssertEqual(try installedKeys(), [console, disc, otherDisc])
    }

    func testTheConsolesOwnDumpWillDo() throws {
        let system = try system()
        let dump = Data(count: 0xE0) + console + Data(count: 1024 - 0xE0 - 16)
        XCTAssertFalse(store.add([try write("/mine/other.bin", Data(count: 1024))], for: system))
        XCTAssertTrue(store.add([try write("/mine/otp.bin", dump)], for: system))
        XCTAssertEqual(try installedKeys(), [console])
    }

    func testFindsTheKeysNearTheGames() throws {
        let system = try system()
        _ = try write("/games/keys.txt", hex(console))
        store.collect(for: system, near: [URL(fileURLWithPath: "/games", isDirectory: true)])
        XCTAssertTrue(store.isReady(system))
    }

    func testXbox360AlsoNeedsApplesConverterFromTheUser() throws {
        let xbox360 = try system("xbox360")
        XCTAssertTrue(store.add([try write("/mine/keys.txt", hex(console))], for: xbox360))
        XCTAssertFalse(store.isReady(xbox360))
        XCTAssertFalse(store.add([try write("/mine/other.dylib", "something else")], for: xbox360))
        // Where Apple's installer puts it.
        _ = try write("/usr/local/lib/libmetalirconverter.dylib", "_IRCompilerAllocCompileAndLink")
        store.collect(for: xbox360, near: [])
        XCTAssertTrue(store.isReady(xbox360))
        XCTAssertTrue(fs.fileExists(atPath: "/system/macxenos/libmetalirconverter.dylib"))
    }

    func testOnlyEncryptedGamesWaitForKeys() throws {
        let wiiU = try system(), xbox360 = try system("xbox360")
        XCTAssertEqual(["wud", "WUX", "wua", "rpx", ""].map(wiiU.needsFirmware(forType:)), [true, true, false, false, false])
        XCTAssertFalse(wiiU.needsFirmware(for: URL(fileURLWithPath: "/games/Mario v1.0", isDirectory: true)))
        XCTAssertTrue(["iso", "zar", ""].allSatisfy(xbox360.needsFirmware(forType:)))
        func isAsked(_ type: String?) -> Bool {
            let query = BIOSQuery(consoleKey: "wiiu", region: nil, gameName: "a", gameFolders: [], gameType: type)
            return PlayerBIOSProviderImpl(firmware: store).need(for: query) != nil
        }
        XCTAssertTrue(isAsked("wux"))
        XCTAssertFalse(isAsked("wua"))
        XCTAssertTrue(isAsked(nil))
    }

    @MainActor
    func testTheGuideAsksForKeysAndTakesMoreLater() throws {
        func guide(_ key: String, isReady: Bool) throws -> PlatformPlayerGuide {
            var bios = try XCTUnwrap(PlatformBIOSInstallerImpl(firmware: store).bios(for: key))
            bios = PlatformBIOS(
                files: bios.files, acceptsAnyVersion: false, size: nil, isReady: isReady, isSearching: false, note: nil,
                hint: bios.hint, guide: bios.guide, guideTitle: bios.guideTitle, isOptional: bios.isOptional, isKeyList: bios.isKeyList
            )
            let core = PlatformCore(name: "Core", credit: LibretroCoreID.cemu.credit, state: .installed)
            return PlatformPlayerGuide(platform: key, core: core, bios: bios, isInUse: true)
        }
        let wiiU = try guide("wiiu", isReady: false), xbox360 = try guide("xbox360", isReady: false)
        XCTAssertTrue(wiiU.steps[1].well?.text.contains("otp.bin") == true)
        XCTAssertEqual(wiiU.steps[1].well?.link?.runs.first?.link?.scheme, "https")
        XCTAssertEqual(wiiU.unfinishedSetup, [], "most games start without")
        XCTAssertTrue(wiiU.steps[2].isDone)
        XCTAssertEqual(xbox360.unfinishedSetup.map(\.title), ["Add the keys"])
        XCTAssertFalse(xbox360.steps[2].isDone)
        XCTAssertEqual(xbox360.steps[1].well?.link?.runs.first?.link?.host(), "developer.apple.com")
        XCTAssertNotNil(try guide("wiiu", isReady: true).steps[1].well, "for the keys of more discs")
    }
}

final class NeoGeoCoreTests: XCTestCase {
    func testIsPlayedByACoreThatGoesWithDonations() throws {
        let neoGeo = try XCTUnwrap(LibretroSystem.system(forConsoleKey: "neogeo"))
        XCTAssertEqual(neoGeo.core, .mame)
        XCTAssertFalse(neoGeo.isArcade, "the console has no coin slot")
        XCTAssertFalse(LibretroSystem.all.contains { $0.core.name == "fbneo" })
    }
}
