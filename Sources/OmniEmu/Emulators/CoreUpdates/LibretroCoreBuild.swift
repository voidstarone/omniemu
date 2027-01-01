import Foundation

/// One of our own builds of a core. Later builds have higher numbers.
struct LibretroCoreBuild: Hashable, Sendable {
    let number: Int
    let download: PinnedDownload
    /// The folder of libraries in the zip, for a core that OmniEmu knows
    /// without one.
    var librariesFolder: String?

    /// A core's zip in OmniEmu's releases. A new build is a new tag, as older
    /// copies of OmniEmu go on asking for the old one.
    static func core(_ name: String, build: Int, sha256: String, size: Int64) -> LibretroCoreBuild {
        LibretroCoreBuild(number: build, download: PinnedDownload(
            url: URL(string: "https://github.com/voidstarone/omniemu/releases/download/core-\(name)-\(build)/\(name)_libretro.zip")!,
            sha256: sha256, size: size
        ))
    }
}

/// Knows the newest build of each core that this OmniEmu can use.
@MainActor
protocol CoreBuildKnowing: AnyObject {
    /// Nil for a core we have no build of.
    func newestBuild(of core: LibretroCoreID) -> LibretroCoreBuild?
}

/// Knows only the builds OmniEmu came with.
@MainActor
final class PinnedCoreBuildsImpl: CoreBuildKnowing {
    func newestBuild(of core: LibretroCoreID) -> LibretroCoreBuild? { core.release }
}

/// Notes beside the cores which builds OmniEmu installed.
struct CoreBuildNotes: Sendable {
    let directory: URL
    let files: FileReading & FileWriting

    /// Zero for one older than every build of ours, such as libretro's. Nil
    /// for the user's own, which stays. One without a note is the user's only
    /// where all OmniEmu ever fetched is noted: it notes no build of libretro's.
    func number(of core: LibretroCoreID) -> Int? {
        guard let note = try? files.readData(from: file(for: core)) else {
            return core.replacesLibretroBuild || core.source == .libretro ? 0 : nil
        }
        let words = String(decoding: note, as: UTF8.self).split(separator: " ")
        // Up to 0.4, OmniEmu noted the checksum alone.
        guard words.count > 1 else {
            guard let release = core.release, words.first.map(String.init) == release.download.sha256 else { return 0 }
            return release.number
        }
        return Int(words[1]) ?? 0
    }

    func isOlder(_ core: LibretroCoreID, than build: LibretroCoreBuild) -> Bool {
        number(of: core).map { $0 < build.number } ?? false
    }

    func write(_ build: LibretroCoreBuild, for core: LibretroCoreID) throws {
        try files.writeData(Data("\(build.download.sha256) \(build.number)".utf8), to: file(for: core), options: .atomic)
    }

    func exists(for core: LibretroCoreID) -> Bool { files.fileExists(atPath: file(for: core).path) }

    /// For a core that is not our build any more.
    func remove(for core: LibretroCoreID) throws {
        if exists(for: core) { try files.removeItem(at: file(for: core)) }
    }

    private func file(for core: LibretroCoreID) -> URL {
        directory.appendingPathComponent("\(core.name)_libretro.build")
    }
}
