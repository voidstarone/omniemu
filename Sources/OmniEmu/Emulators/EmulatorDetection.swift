import Foundation

/// How one emulator is found on the Mac, declared by its `EmulatorBackend`.
/// `EmulatorDetector` asks every backend and knows none of them.
struct EmulatorDetection: Sendable {
    /// Where to look.
    struct Place: Sendable {
        let fs: FileSystem
        let home: URL

        /// The folders holding `.app` bundles: system-wide, then per user.
        var applicationRoots: [URL] {
            [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        }

        func supportFolder(_ path: String) -> URL {
            home.appendingPathComponent("Library/Application Support/\(path)")
        }

        /// The text of a file below Application Support; nil without one.
        func supportText(_ path: String) -> String? {
            guard let data = try? fs.readData(from: supportFolder(path)) else { return nil }
            return String(data: data, encoding: .utf8)
        }

        func isExecutable(_ path: String) -> Bool {
            EmulatorDetection.isExecutable(path, fs: fs)
        }
    }

    /// What an emulator's config entry starts with.
    struct Installation: Sendable {
        let executable: String
        var gameFolders: [String] = []
        var extraArgs: [String] = []
        var lightgunExtraArgs: [String] = []
    }

    static func isExecutable(_ path: String, fs: FileSystem) -> Bool {
        var isDirectory: ObjCBool = false
        guard fs.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
        return fs.isExecutableFile(atPath: path)
    }

    static let usualMissingStatus = String(localized: "Not installed — look in /Applications or ~/Applications")

    let find: @Sendable (Place) -> Installation?
    /// Describes an executable the user points at, for an emulator that can
    /// be installed anywhere; nil when only `find` can tell.
    var installation: (@Sendable (_ executable: String) -> Installation)?
    /// What the setup assistant says when it is not found.
    var missingStatus = EmulatorDetection.usualMissingStatus

    /// An app in the Applications folders, or its bare build output below
    /// ~/Developer.
    /// - Parameters:
    ///   - app: Bundle name, e.g. "PCSX2.app".
    ///   - binaries: Executable names inside the bundle or the build output.
    ///   - gameFolders: Mines the emulator's own settings for the folders
    ///     of the user's games.
    static func app(
        _ app: String,
        binaries: [String],
        developerDirectory: String,
        extraArgs: [String],
        gameFolders: @escaping @Sendable (Place) -> [String] = { _ in [] }
    ) -> EmulatorDetection {
        EmulatorDetection(find: { place in
            // Bundles keep their binaries under Contents/MacOS; a build
            // output holds them directly.
            let folders = place.applicationRoots.map { $0.appendingPathComponent("\(app)/Contents/MacOS") }
                + [place.home.appendingPathComponent("Developer/\(developerDirectory)")]
            let candidates = folders.flatMap { folder in binaries.map { folder.appendingPathComponent($0).path } }
            guard let executable = candidates.first(where: place.isExecutable) else { return nil }
            return Installation(executable: executable, gameFolders: gameFolders(place), extraArgs: extraArgs)
        })
    }

    /// The game folders `parse` reads in a settings file below Application
    /// Support; none when it cannot be read.
    static func folders(
        in settings: String, parse: @escaping @Sendable (String) -> [String]
    ) -> @Sendable (Place) -> [String] {
        { place in place.supportText(settings).map(parse) ?? [] }
    }
}
