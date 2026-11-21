import Foundation

/// One directory an emulator scans for playable media.
struct MediaDirectoryConfig: Codable, Hashable, Sendable {
    /// Absolute path to a directory containing game media.
    var path: String
    /// Optional grouping hint. For MAME this names the software-list machine
    /// (e.g. "megadriv"); other emulators may use it as a system label.
    var group: String?
}

/// Configuration for one emulator backend.
struct EmulatorConfig: Codable, Sendable {
    /// Stable backend id, e.g. "mame" or "pcsx2".
    var id: String
    var displayName: String
    var executable: String
    var mediaDirectories: [MediaDirectoryConfig]
    var artworkDirectories: [String]
    var extraArgs: [String]
    /// Extra arguments appended when launching with light guns active.
    var lightgunExtraArgs: [String]

    init(id: String, displayName: String, executable: String, mediaDirectories: [MediaDirectoryConfig] = [], artworkDirectories: [String] = [], extraArgs: [String] = [], lightgunExtraArgs: [String] = []) {
        self.id = id
        self.displayName = displayName
        self.executable = executable
        self.mediaDirectories = mediaDirectories
        self.artworkDirectories = artworkDirectories
        self.extraArgs = extraArgs
        self.lightgunExtraArgs = lightgunExtraArgs
    }
}

/// One gun slot: pins a serial path to a player position and optionally
/// forces a driver. Empty `serialPath` = auto-detect at that position.
struct RecoilGunSlotConfig: Codable, Sendable, Equatable {
    var serialPath: String
    /// Driver type id ("rs3-reaper", "openfire-protocol", a plugin typeID...)
    /// or empty for VID-based auto-detection.
    var driver: String

    init(serialPath: String = "", driver: String = "") {
        self.serialPath = serialPath
        self.driver = driver
    }
}

/// Recoil feedback settings. Hooks MAME's `-output network` server and
/// drives light guns through the driver registry.
struct RecoilConfig: Codable, Sendable {
    var enabled: Bool
    /// MAME output server host and port (the server listens on 8000).
    var host: String
    var port: UInt16
    /// Gun slots in player order. Slots with explicit serial paths are
    /// pinned; empty slots are filled by auto-detection, so mixed brands
    /// work without config.
    var gunSlots: [RecoilGunSlotConfig]
    /// Legacy: explicit serial paths (migrated to gunSlots on load).
    var gunSerialPaths: [String]
    /// Screen mode sent on game start: "", "16:9" or "4:3".
    var screenMode: String

    init(enabled: Bool = true, host: String = "127.0.0.1", port: UInt16 = 8000, gunSlots: [RecoilGunSlotConfig] = [], gunSerialPaths: [String] = [], screenMode: String = "") {
        self.enabled = enabled
        self.host = host
        self.port = port
        self.gunSlots = gunSlots
        self.gunSerialPaths = gunSerialPaths
        self.screenMode = screenMode
    }
}

/// Sinden light gun mode. When enabled, light gun games get a white
/// tracking border overlay on screen. Games still launch fullscreen; the
/// border sits on top of the screen edges.
struct SindenBorderConfig: Codable, Sendable {
    var enabled: Bool
    /// Border strip thickness on each side, as a fraction of the screen
    /// height (0.01...0.05 sensible).
    var borderThickness: Double
    /// Legacy cabinet-mode override from before Sinden became a settings
    /// mode; no longer read, kept so old configs still decode.
    var manualEnabled: Bool

    init(enabled: Bool = true, borderThickness: Double = 0.02, manualEnabled: Bool = false) {
        self.enabled = enabled
        self.borderThickness = borderThickness
        self.manualEnabled = manualEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case borderThickness
        case manualEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        borderThickness = try container.decode(Double.self, forKey: .borderThickness)
        manualEnabled = try container.decodeIfPresent(Bool.self, forKey: .manualEnabled) ?? false
    }
}

struct AppConfig: Codable, Sendable {
    var emulators: [EmulatorConfig]
    var cabinetScreenIndex: Int
    /// Download missing artwork from the network into the local artwork store.
    var downloadArtwork: Bool
    /// Maps "emulatorID:systemKey" to a libretro-thumbnails system directory,
    /// e.g. "mame:megadriv" -> "Sega - Mega Drive - Genesis".
    var thumbnailSystems: [String: String]
    /// Recoil feedback settings; nil means disabled.
    var recoil: RecoilConfig?
    /// Sinden border settings; nil means disabled.
    var sindenBorder: SindenBorderConfig?
    /// Filesystem locations. Older config files omit this key and fall back
    /// to the standard per-user directories.
    var paths: AppPaths = .defaultPaths()

    /// Location of the config file in the standard support directory. Loading
    /// with custom paths goes through `configURL(for:)` instead.
    static var configURL: URL {
        configURL(for: .defaultPaths())
    }

    private static func configURL(for paths: AppPaths) -> URL {
        paths.supportDirectory.appendingPathComponent("config.json")
    }

    /// Per-emulator config migrations, run on every load. A migration returns
    /// true when it modified the entry so the result is persisted.
    private static let emulatorMigrations: [String: @Sendable (inout EmulatorConfig) -> Bool] = [
        // MAME 0.289 removed the -fullscreen option (fullscreen is the
        // default; -window opts out). Strip it from stale configs. Also fill
        // fullscreen edges with cabinet artwork: crop the letterbox and fall
        // back to Mamer's generic cabinet bezel when a game ships no artwork
        // of its own.
        "mame": { emulator in
            var changed = false
            let before = emulator.extraArgs.count + emulator.lightgunExtraArgs.count
            emulator.extraArgs.removeAll { $0 == "-fullscreen" }
            emulator.lightgunExtraArgs.removeAll { $0 == "-fullscreen" }
            changed = before != emulator.extraArgs.count + emulator.lightgunExtraArgs.count
            if !emulator.extraArgs.contains("-artwork_crop") {
                emulator.extraArgs.append("-artwork_crop")
                changed = true
            }
            if !emulator.extraArgs.contains("-fallback_artwork") {
                emulator.extraArgs += ["-fallback_artwork", "mamer-fallback"]
                changed = true
            }
            return changed
        },
    ]

    static func load(fs: FileSystem = DefaultFileSystem(), paths: AppPaths = .defaultPaths()) -> AppConfig {
        let url = configURL(for: paths)
        let data: Data
        do {
            data = try fs.readData(from: url)
        } catch {
            // A missing file is a normal first run; an existing file that
            // cannot be read must not be silently replaced by defaults.
            guard fs.fileExists(atPath: url.path) else {
                return writeDefaults(fs: fs, paths: paths)
            }
            NSLog("AppConfig: failed to read config at %@: %@", url.path, error.localizedDescription)
            quarantineConfig(data: nil, fs: fs, paths: paths)
            return writeDefaults(fs: fs, paths: paths)
        }

        let cfg: AppConfig
        do {
            cfg = try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            NSLog("AppConfig: failed to decode config at %@: %@", url.path, error.localizedDescription)
            quarantineConfig(data: data, fs: fs, paths: paths)
            return writeDefaults(fs: fs, paths: paths)
        }

        var changed = false
        // Expand "~" so tilde paths validate and launch. Entries whose
        // executable is temporarily missing (unmounted volume, disconnected
        // drive) are kept in the config so reconnecting restores them;
        // providers skip unavailable entries for the current session.
        let expanded = cfg.emulators.map { emulator -> EmulatorConfig in
            var copy = emulator
            copy.executable = (copy.executable as NSString).expandingTildeInPath
            return copy
        }
        let sanitized = expanded.map { emulator -> EmulatorConfig in
            var copy = emulator
            if let migrate = Self.emulatorMigrations[copy.id], migrate(&copy) {
                changed = true
            }
            return copy
        }
        // nil recoil/sindenBorder stays nil: the documented "nil means
        // disabled" is preserved instead of silently enabling features.
        var recoil = cfg.recoil
        // Migrate legacy serial-path lists into gun slots.
        if var migrated = recoil, migrated.gunSlots.isEmpty && !migrated.gunSerialPaths.isEmpty {
            migrated.gunSlots = migrated.gunSerialPaths.map { RecoilGunSlotConfig(serialPath: $0) }
            migrated.gunSerialPaths = []
            recoil = migrated
            changed = true
        }
        let cleaned = AppConfig(emulators: sanitized, cabinetScreenIndex: cfg.cabinetScreenIndex, downloadArtwork: cfg.downloadArtwork, thumbnailSystems: cfg.thumbnailSystems, recoil: recoil, sindenBorder: cfg.sindenBorder, paths: cfg.paths)
        if changed {
            try? cleaned.save(fs: fs)
        }
        return cleaned
    }

    /// Emulators whose executable is present right now, with "~" expanded.
    /// Unavailable entries remain in `emulators` so an unmounted volume or a
    /// tilde path that resolves later restores them without user action.
    func availableEmulators(fs: FileSystem = DefaultFileSystem()) -> [EmulatorConfig] {
        emulators.compactMap { emulator in
            let executable = (emulator.executable as NSString).expandingTildeInPath
            guard Self.isExecutableFile(executable, fs: fs) else { return nil }
            var copy = emulator
            copy.executable = executable
            return copy
        }
    }

    /// Writes a fresh default config and returns it. Save failures are
    /// logged; the app can still run from the in-memory defaults.
    private static func writeDefaults(fs: FileSystem, paths: AppPaths) -> AppConfig {
        let defaults = makeDefault(fs: fs, paths: paths)
        do {
            try defaults.save(fs: fs)
        } catch {
            NSLog("AppConfig: failed to save default config: %@", error.localizedDescription)
        }
        return defaults
    }

    /// Copies an unreadable/corrupt config aside before defaults replace it,
    /// so the user's settings remain recoverable.
    private static func quarantineConfig(data: Data?, fs: FileSystem, paths: AppPaths) {
        let url = configURL(for: paths)
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let quarantineURL = url.appendingPathExtension("corrupt-\(stamp)")
        do {
            let contents: Data
            if let data {
                contents = data
            } else {
                contents = try fs.readData(from: url)
            }
            try fs.writeData(contents, to: quarantineURL, options: .atomic)
            try fs.removeItem(at: url)
            NSLog("AppConfig quarantined unreadable config at %@", quarantineURL.path)
        } catch {
            NSLog("AppConfig config quarantine failed: %@", error.localizedDescription)
        }
    }

    static func makeDefault(fs: FileSystem = DefaultFileSystem(), paths: AppPaths = .defaultPaths()) -> AppConfig {
        var emulators: [EmulatorConfig] = []

        // MAME.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let mameDir = home.appendingPathComponent("Documents/mame0289-arm64")
        let mame = mameDir.appendingPathComponent("mame")
        if isExecutableFile(mame.path, fs: fs) {
            var media = [MediaDirectoryConfig(path: mameDir.appendingPathComponent("roms").path)]
            var art: [String] = []

            let volume = URL(fileURLWithPath: "/Volumes/media/games/roms/mame/mame0289-arm64")
            if fs.fileExists(atPath: volume.path) {
                media.append(MediaDirectoryConfig(path: volume.appendingPathComponent("roms").path))
                art.append(volume.appendingPathComponent("snap").path)
            }

            emulators.append(EmulatorConfig(
                id: "mame",
                displayName: "MAME",
                executable: mame.path,
                mediaDirectories: media,
                artworkDirectories: art,
                extraArgs: ["-artwork_crop", "-fallback_artwork", "mamer-fallback"],
                lightgunExtraArgs: ["-lightgun"]
            ))
        }

        // PCSX2, if present.
        for candidate in [home.appendingPathComponent("Developer/pcsx2"), home.appendingPathComponent("Applications/pcsx2.app")] {
            let exe = pcsx2Executable(at: candidate, fs: fs)
            if let exe, isExecutableFile(exe.path, fs: fs) {
                emulators.append(EmulatorConfig(
                    id: "pcsx2",
                    displayName: "PCSX2",
                    executable: exe.path,
                    mediaDirectories: [],
                    artworkDirectories: [],
                    extraArgs: ["-fullscreen"]
                ))
                break
            }
        }

        return AppConfig(
            emulators: emulators,
            cabinetScreenIndex: 0,
            downloadArtwork: true,
            thumbnailSystems: Self.defaultThumbnailSystems,
            recoil: RecoilConfig(),
            sindenBorder: SindenBorderConfig(),
            paths: paths
        )
    }

    /// Common libretro-thumbnails system directories for MAME software-list machines.
    static let defaultThumbnailSystems: [String: String] = [
        "mame:": "MAME",
        "mame:megadriv": "Sega - Mega Drive - Genesis",
        "mame:snes": "Nintendo - Super Nintendo Entertainment System",
        "mame:nes": "Nintendo - Nintendo Entertainment System",
        "mame:a2600": "Atari - 2600",
        "mame:a5200": "Atari - 5200",
        "mame:a7800": "Atari - 7800",
        "mame:lynx": "Atari - Lynx",
        "mame:gb": "Nintendo - Game Boy",
        "mame:gbc": "Nintendo - Game Boy Color",
        "mame:gba": "Nintendo - Game Boy Advance",
        "mame:n64": "Nintendo - Nintendo 64",
        "mame:pce": "NEC - PC Engine - TurboGrafx 16",
        "mame:pcenginecd": "NEC - PC Engine CD - TurboGrafx-CD",
        "mame:segacd": "Sega - Mega-CD - Sega CD",
        "mame:genesis": "Sega - Mega Drive - Genesis",
        "mame:sms": "Sega - Master System - Mark III",
        "mame:gamegear": "Sega - Game Gear",
        "mame:saturn": "Sega - Saturn",
        "mame:psx": "Sony - PlayStation",
        "mame:ngp": "SNK - Neo Geo Pocket",
        "mame:ngpc": "SNK - Neo Geo Pocket Color",
        "pcsx2:ps2": "Sony - PlayStation 2",
    ]

    private static func isExecutableFile(_ path: String, fs: FileSystem) -> Bool {
        var isDir: ObjCBool = false
        guard fs.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return fs.isExecutableFile(atPath: path)
    }

    private static func pcsx2Executable(at url: URL, fs: FileSystem) -> URL? {
        if url.pathExtension == "app" {
            return url.appendingPathComponent("Contents/MacOS/pcsx2-qt")
        }
        for name in ["pcsx2-qt", "pcsx2"] {
            let candidate = url.appendingPathComponent(name)
            if isExecutableFile(candidate.path, fs: fs) {
                return candidate
            }
        }
        return nil
    }

    func save(fs: FileSystem = DefaultFileSystem()) throws {
        let dir = paths.supportDirectory
        try fs.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder.pretty.encode(self)
        try fs.writeData(data, to: Self.configURL(for: paths), options: .atomic)
    }
}

extension AppConfig {
    enum CodingKeys: String, CodingKey {
        case emulators
        case cabinetScreenIndex
        case downloadArtwork
        case thumbnailSystems
        case recoil
        case sindenBorder
        case paths
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        emulators = try container.decode([EmulatorConfig].self, forKey: .emulators)
        cabinetScreenIndex = try container.decode(Int.self, forKey: .cabinetScreenIndex)
        downloadArtwork = try container.decode(Bool.self, forKey: .downloadArtwork)
        thumbnailSystems = try container.decode([String: String].self, forKey: .thumbnailSystems)
        recoil = try container.decodeIfPresent(RecoilConfig.self, forKey: .recoil)
        sindenBorder = try container.decodeIfPresent(SindenBorderConfig.self, forKey: .sindenBorder)
        paths = try container.decodeIfPresent(AppPaths.self, forKey: .paths) ?? .defaultPaths()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(emulators, forKey: .emulators)
        try container.encode(cabinetScreenIndex, forKey: .cabinetScreenIndex)
        try container.encode(downloadArtwork, forKey: .downloadArtwork)
        try container.encode(thumbnailSystems, forKey: .thumbnailSystems)
        try container.encodeIfPresent(recoil, forKey: .recoil)
        try container.encodeIfPresent(sindenBorder, forKey: .sindenBorder)
        try container.encode(paths, forKey: .paths)
    }
}

extension JSONEncoder {
    static var pretty: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
}
