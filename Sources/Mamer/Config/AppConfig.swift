import Foundation

/// One directory an emulator scans for playable media.
struct MediaDirectoryConfig: Codable, Hashable, Sendable {
    /// Absolute path to a directory containing game media.
    var path: String
    /// Optional grouping hint. For MAME this names the software-list machine
    /// (e.g. "megadriv"); other emulators may use it as a system label.
    var group: String?

    private enum CodingKeys: String, CodingKey {
        case path
        case group
    }

    init(path: String, group: String? = nil) {
        self.path = path
        self.group = group
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Tolerant: a hand-edited entry without a path is kept as empty and
        // pruned on load instead of failing the whole config decode.
        path = try container.decodeIfPresent(String.self, forKey: .path) ?? ""
        group = try container.decodeIfPresent(String.self, forKey: .group)
    }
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

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case executable
        case mediaDirectories
        case artworkDirectories
        case extraArgs
        case lightgunExtraArgs
    }

    /// Tolerant decoding: missing optional-ish fields fall back to sensible
    /// defaults so one damaged entry cannot sink the whole config. Only the
    /// backend id is required; an empty id is pruned by AppConfig on load.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? id
        executable = try container.decodeIfPresent(String.self, forKey: .executable) ?? ""
        mediaDirectories = try container.decodeIfPresent([MediaDirectoryConfig].self, forKey: .mediaDirectories) ?? []
        artworkDirectories = try container.decodeIfPresent([String].self, forKey: .artworkDirectories) ?? []
        extraArgs = try container.decodeIfPresent([String].self, forKey: .extraArgs) ?? []
        lightgunExtraArgs = try container.decodeIfPresent([String].self, forKey: .lightgunExtraArgs) ?? []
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

extension KeyedDecodingContainer {
    /// Tolerant decoding for hand-editable config files: a missing key yields
    /// nil, and a damaged or mistyped value is logged and also yields nil, so
    /// the caller falls back to its default instead of failing (and
    /// resetting) the whole config.
    fileprivate func decodeLenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        do {
            return try decodeIfPresent(type, forKey: key)
        } catch {
            NSLog("AppConfig: ignoring damaged value for key \"%@\": %@", key.stringValue, String(describing: error))
            return nil
        }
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
        // A partial section keeps the keys it has; the rest take the same
        // defaults as `init()`.
        let defaults = SindenBorderConfig()
        enabled = container.decodeLenient(Bool.self, forKey: .enabled) ?? defaults.enabled
        borderThickness = container.decodeLenient(Double.self, forKey: .borderThickness) ?? defaults.borderThickness
        manualEnabled = container.decodeLenient(Bool.self, forKey: .manualEnabled) ?? defaults.manualEnabled
    }
}

/// Legacy two-gun mouse indices, superseded by MAMEMappingConfig. Kept so
/// configs written before the layered mapping system still decode; the
/// light gun row migrates into `AppConfig.mameMappings` on load.
struct GunMAMEConfig: Codable, Equatable, Sendable {
    var player1MouseIndex: Int
    var player2MouseIndex: Int

    init(player1MouseIndex: Int = 3, player2MouseIndex: Int = 4) {
        self.player1MouseIndex = player1MouseIndex
        self.player2MouseIndex = player2MouseIndex
    }
}

/// On-screen axis bounds a gun actually reaches, in virtual-device units
/// (0...4095). The gun camera's field of view is taller than a 16:9 screen,
/// so the reported Y range only spans part of the virtual range; MAME maps
/// the raw values directly to the screen and needs these bounds to cover it
/// edge to edge. Captured by the calibration tool; nil = full range.
struct GunCalibrationConfig: Codable, Equatable, Sendable {
    var xMin: Double = 0
    var xMax: Double = 4095
    var yMin: Double = 0
    var yMax: Double = 4095
    /// True when fitted from shots at known targets (`GunAimFit`). Only
    /// fitted configs go to the MamerGunHID driver: older edge-sampled
    /// configs clipped at the gun's Y limit and misplace aim.
    var fitted: Bool = false

    init(xMin: Double = 0, xMax: Double = 4095, yMin: Double = 0, yMax: Double = 4095, fitted: Bool = false) {
        self.xMin = xMin
        self.xMax = xMax
        self.yMin = yMin
        self.yMax = yMax
        self.fitted = fitted
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A partial section keeps the keys it has; a missing bound means
        // the full range, same as `init()`.
        let defaults = GunCalibrationConfig()
        xMin = container.decodeLenient(Double.self, forKey: .xMin) ?? defaults.xMin
        xMax = container.decodeLenient(Double.self, forKey: .xMax) ?? defaults.xMax
        yMin = container.decodeLenient(Double.self, forKey: .yMin) ?? defaults.yMin
        yMax = container.decodeLenient(Double.self, forKey: .yMax) ?? defaults.yMax
        fitted = container.decodeLenient(Bool.self, forKey: .fitted) ?? defaults.fitted
    }

    /// MAME env vars carrying the bounds into the IOHID lightgun provider,
    /// suffixed with the gun slot so each gun gets its own range.
    func environment(slot: Int) -> [String: String] {
        let suffix = "_S\(slot)"
        return [
            "MAMER_LIGHTGUN_XMIN" + suffix: String(xMin),
            "MAMER_LIGHTGUN_XMAX" + suffix: String(xMax),
            "MAMER_LIGHTGUN_YMIN" + suffix: String(yMin),
            "MAMER_LIGHTGUN_YMAX" + suffix: String(yMax),
        ]
    }
}

struct AppConfig: Codable, Sendable {
    var emulators: [EmulatorConfig]
    /// Backend ids the user removed in Preferences. Auto-detection skips
    /// them so a deliberately removed emulator does not reappear.
    var disabledEmulatorIDs: [String]
    /// The platforms the user plays, with their game and artwork folders.
    var platforms: [PlatformConfig] = []
    /// Emulator id by console key, for platforms the user picked one for;
    /// the others run in the emulator that needs no picking.
    var consoleEmulators: [String: String] = [:]
    /// True once the first-launch setup wizard finished. Defaults true so
    /// configs written before the wizard existed are treated as set up.
    var setupCompleted: Bool = true
    var cabinetScreenIndex: Int
    /// Download missing artwork from the network into the local artwork store.
    var downloadArtwork: Bool
    /// Warp the system cursor to a fixed safe spot whenever a gun (absolute
    /// mouse) reports movement, so gun aim never drags the macOS pointer.
    /// Trackpads and mice keep normal control between gun reports.
    var pinSystemCursor: Bool = true
    /// Route guns through the virtual-HID pipeline: the gun-daemon helper
    /// seizes the real guns and the MamerGunHID system extension publishes
    /// virtual absolute mice and joysticks for emulators and Mamer.
    /// Requires the system extension to be installed and approved.
    var gunDaemonEnabled: Bool = false
    /// Explicit opt-in for gun-controlled system cursor: lets the gunwarp
    /// tool warp the cursor to the gun's aim. The watchdog daemon keeps
    /// the tool alive only while this is on AND a gun is plugged in, so
    /// the cursor can never be pinned by a stale tool. Needs the gun
    /// daemon (virtual-HID mode) to be on.
    var gunCursorEnabled: Bool = false
    /// `ControlChoice` ids the cabinet's control-selector panel leaves
    /// out. Empty shows every docked controller; ids the running build
    /// does not know are ignored.
    var hiddenControlChoiceIDs: [String] = []
    /// Details shown under each title in the desktop and cabinet grids.
    var gameTileCaptions = GameTileCaptions()
    /// Maps "emulatorID:systemKey" to a libretro-thumbnails system directory,
    /// e.g. "mame:megadriv" -> "Sega - Mega Drive - Genesis".
    var thumbnailSystems: [String: String]
    /// Priority, on/off state and platforms of the metadata sources.
    var metadataAgents = MetadataAgentSettings()
    /// Recoil feedback settings; nil means disabled.
    var recoil: RecoilConfig?
    /// Sinden border settings; nil means disabled.
    var sindenBorder: SindenBorderConfig?
    /// Legacy: MAME mouse indices for the two light guns, superseded by
    /// `mameMappings`. Kept only so configs written before the layered
    /// mapping system still decode; `finalized` migrates the value.
    var gunMAME: GunMAMEConfig?
    /// System-wide MAME device assignments per controller type; nil falls
    /// back to the built-in defaults.
    var mameMappings: MAMEMappingConfig?
    /// RS3 Reaper per-control rebindings (captured raw inputs + MAME
    /// button ports); nil means every control uses the manual defaults.
    var reaperBindings: ReaperBindingConfig? = nil
    /// Global MAME port overrides (port type to input sequence), written
    /// into the ctrlr file's default system so they apply to every MAME
    /// game. With `mameMappings` and `reaperBindings` they make up the
    /// global MAME controls; per-game overrides live in
    /// `MAMEGameMappingStore`. Empty means none.
    var mamePortOverrides = MAMEPortOverrides()
    /// Per-gun on-screen axis bounds captured by the calibration tool,
    /// keyed by gun slot (1/2); nil lets MAME use the virtual devices'
    /// full 0...4095 range for every gun.
    var gunCalibration: [Int: GunCalibrationConfig]? = nil
    /// Filesystem locations. Older config files omit this key and fall back
    /// to the standard per-user directories.
    var paths: AppPaths = .defaultPaths()
    /// Directory holding config.plist: the bootstrap location `load` read
    /// from, never persisted. It is deliberately independent of
    /// `paths.supportDirectory`: the config names the relocatable support
    /// directory, so it cannot live inside it, or the next launch (which
    /// only knows the bootstrap location) would read a stale file.
    var configDirectory: URL = AppPaths.defaultPaths().supportDirectory

    /// Location of the config file in the standard support directory. Loading
    /// from another bootstrap directory goes through `configFileURL(in:)`.
    static var configURL: URL {
        configFileURL(in: AppPaths.defaultPaths().supportDirectory)
    }

    /// Configs from before the plist era lived at config.json in the same
    /// directory; the first successful load migrates and removes them.
    private static func legacyJSONURL(in directory: URL) -> URL {
        directory.appendingPathComponent("config.json")
    }

    private static func configFileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("config.plist")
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

    /// Loads the config from `paths.supportDirectory` (the bootstrap
    /// location). Every later `save` of the returned config writes back to
    /// that same directory, even after the user relocates the support
    /// directory in Preferences; `paths` inside the config only governs
    /// where other data lives.
    static func load(
        fs: FileSystem = DefaultFileSystem(),
        paths: AppPaths = .defaultPaths(),
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig] = EmulatorDetector.detect,
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig? = EmulatorDetector.mameConfig
    ) -> AppConfig {
        let url = Self.configFileURL(in: paths.supportDirectory)
        let data: Data
        do {
            data = try fs.readData(from: url)
        } catch {
            // A missing file is a normal first run, or the first run after an
            // older version: try migrating the legacy JSON config before
            // falling back to defaults. An existing file that cannot be read
            // must not be silently replaced by defaults.
            guard fs.fileExists(atPath: url.path) else {
                if let migrated = migrateLegacyJSON(fs: fs, paths: paths, detectEmulators: detectEmulators, detectMAME: detectMAME) {
                    return migrated
                }
                return writeDefaults(fs: fs, paths: paths, detectEmulators: detectEmulators, detectMAME: detectMAME)
            }
            NSLog("AppConfig: failed to read config at %@: %@", url.path, error.localizedDescription)
            quarantineConfig(data: nil, at: url, fs: fs)
            return writeDefaults(fs: fs, paths: paths, detectEmulators: detectEmulators, detectMAME: detectMAME)
        }

        let cfg: AppConfig
        do {
            cfg = try PropertyListDecoder().decode(AppConfig.self, from: data)
        } catch {
            NSLog("AppConfig: failed to decode config at %@: %@", url.path, error.localizedDescription)
            quarantineConfig(data: data, at: url, fs: fs)
            return writeDefaults(fs: fs, paths: paths, detectEmulators: detectEmulators, detectMAME: detectMAME)
        }

        let (cleaned, changed) = finalized(
            from: cfg,
            fs: fs,
            paths: paths,
            detectEmulators: detectEmulators,
            detectMAME: detectMAME
        )
        if changed {
            do {
                try cleaned.save(fs: fs)
            } catch {
                NSLog("AppConfig: failed to save repaired config at %@: %@", url.path, error.localizedDescription)
            }
        }
        return cleaned
    }

    /// Migrates the pre-plist config.json to config.plist. Returns the
    /// finalized config when the legacy file exists and decodes; the legacy
    /// file is removed only once the plist is safely written, so a failed
    /// save never loses the user's settings. A corrupt legacy file is
    /// quarantined and nil is returned so the caller falls back to defaults.
    private static func migrateLegacyJSON(
        fs: FileSystem,
        paths: AppPaths,
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig],
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig?
    ) -> AppConfig? {
        let legacyURL = legacyJSONURL(in: paths.supportDirectory)
        guard fs.fileExists(atPath: legacyURL.path) else { return nil }
        let data: Data
        do {
            data = try fs.readData(from: legacyURL)
        } catch {
            NSLog("AppConfig: failed to read legacy config at %@: %@", legacyURL.path, error.localizedDescription)
            quarantineConfig(data: nil, at: legacyURL, fs: fs)
            return nil
        }
        let cfg: AppConfig
        do {
            cfg = try JSONDecoder().decode(AppConfig.self, from: data)
        } catch {
            NSLog("AppConfig: failed to decode legacy config at %@: %@", legacyURL.path, error.localizedDescription)
            quarantineConfig(data: data, at: legacyURL, fs: fs)
            return nil
        }
        let (cleaned, _) = finalized(
            from: cfg,
            fs: fs,
            paths: paths,
            detectEmulators: detectEmulators,
            detectMAME: detectMAME
        )
        // Persist to the directory the config was loaded from; a legacy file
        // without a paths key must never leak the default support directory
        // into a save.
        var migrated = cleaned
        migrated.paths = paths
        do {
            try migrated.save(fs: fs)
        } catch {
            // Keep the legacy file: it is still the only persisted copy, and
            // the next launch retries the migration.
            NSLog("AppConfig: failed to save migrated config, keeping %@: %@", legacyURL.path, error.localizedDescription)
            return migrated
        }
        do {
            try fs.removeItem(at: legacyURL)
        } catch {
            NSLog("AppConfig: failed to remove legacy config at %@: %@", legacyURL.path, error.localizedDescription)
        }
        NSLog("AppConfig: migrated legacy config.json to config.plist")
        return migrated
    }

    /// A step's output plus whether it changed its input, so `load` knows
    /// whether the repaired config must be persisted.
    private struct Step<Value> {
        var value: Value
        var changed = false
    }

    /// Sanitises, migrates and re-detects `cfg`. Returns the finalized
    /// config plus whether anything changed (so callers know to persist).
    /// Starts from a copy of `cfg`, so a field added to `AppConfig` is
    /// carried through without this function being touched.
    private static func finalized(
        from cfg: AppConfig,
        fs: FileSystem,
        paths: AppPaths,
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig],
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig?
    ) -> (AppConfig, Bool) {
        var result = cfg
        result.configDirectory = paths.supportDirectory

        let sanitized = sanitize(cfg.emulators)
        let migrated = migrateEmulators(sanitized.value)
        let detected = detectMissing(
            in: migrated.value,
            disabledIDs: Set(cfg.disabledEmulatorIDs),
            fs: fs,
            detectEmulators: detectEmulators,
            detectMAME: detectMAME
        )
        result.emulators = detected.value
        // Folders a newly found emulator already knew go to its platforms.
        let knownIDs = Set(migrated.value.map(\.id))
        result.adoptFolders { !knownIDs.contains($0.id) }

        // nil recoil/sindenBorder stays nil: the documented "nil means
        // disabled" is preserved instead of silently enabling features.
        let recoil = migrateRecoil(cfg.recoil)
        result.recoil = recoil.value

        let mappings = migrateMappings(cfg.mameMappings, legacyGuns: cfg.gunMAME)
        result.mameMappings = mappings.value
        // The legacy value is never kept: it is either migrated into the
        // layered mapping above or superseded by it.
        result.gunMAME = nil

        let changed = sanitized.changed || migrated.changed || detected.changed
            || recoil.changed || mappings.changed
        return (result, changed)
    }

    /// Expands "~" so tilde paths validate and launch. Entries whose
    /// executable is temporarily missing (unmounted volume, disconnected
    /// drive) are kept so reconnecting restores them; providers skip
    /// unavailable entries for the current session. Entries without a
    /// backend id can never map to a provider, so a hand-edited or
    /// partially damaged file drops them instead of blocking the whole
    /// config.
    private static func sanitize(_ emulators: [EmulatorConfig]) -> Step<[EmulatorConfig]> {
        var changed = false
        let kept = emulators.compactMap { emulator -> EmulatorConfig? in
            guard !emulator.id.isEmpty else {
                NSLog("AppConfig: dropping emulator entry with empty id: %@", emulator.displayName)
                changed = true
                return nil
            }
            var copy = emulator
            copy.executable = (copy.executable as NSString).expandingTildeInPath
            copy.mediaDirectories = emulator.mediaDirectories.filter { !$0.path.isEmpty }
            return copy
        }
        return Step(value: kept, changed: changed)
    }

    /// Applies the per-emulator migrations in `emulatorMigrations`.
    private static func migrateEmulators(_ emulators: [EmulatorConfig]) -> Step<[EmulatorConfig]> {
        var changed = false
        let migrated = emulators.map { emulator -> EmulatorConfig in
            var copy = emulator
            if let migrate = emulatorMigrations[copy.id], migrate(&copy) {
                changed = true
            }
            return copy
        }
        return Step(value: migrated, changed: changed)
    }

    /// Auto-detects console emulators installed in the standard app
    /// folders, and MAME at its default install location: a missing entry
    /// comes back while the binary is present, a removed (disabled) one
    /// stays gone.
    private static func detectMissing(
        in emulators: [EmulatorConfig],
        disabledIDs: Set<String>,
        fs: FileSystem,
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig],
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig?
    ) -> Step<[EmulatorConfig]> {
        var result = emulators
        var changed = false
        let knownIDs = Set(emulators.map(\.id))
        let detected = detectEmulators(fs).filter { !knownIDs.contains($0.id) && !disabledIDs.contains($0.id) }
        if !detected.isEmpty {
            result += detected
            changed = true
        }
        if !knownIDs.contains("mame"), !disabledIDs.contains("mame"), let mame = detectMAME(fs) {
            result.append(mame)
            changed = true
        }
        return Step(value: result, changed: changed)
    }

    /// Migrates legacy serial-path lists into gun slots.
    private static func migrateRecoil(_ recoil: RecoilConfig?) -> Step<RecoilConfig?> {
        guard var migrated = recoil, migrated.gunSlots.isEmpty, !migrated.gunSerialPaths.isEmpty else {
            return Step<RecoilConfig?>(value: recoil)
        }
        migrated.gunSlots = migrated.gunSerialPaths.map { RecoilGunSlotConfig(serialPath: $0) }
        migrated.gunSerialPaths = []
        return Step<RecoilConfig?>(value: migrated, changed: true)
    }

    /// Migrates the pre-layering two-gun mouse indices into the light gun
    /// row of the per-controller-type mapping system.
    private static func migrateMappings(_ mappings: MAMEMappingConfig?, legacyGuns: GunMAMEConfig?) -> Step<MAMEMappingConfig?> {
        guard mappings == nil, let legacyGuns else {
            return Step<MAMEMappingConfig?>(value: mappings)
        }
        let migrated = MAMEMappingConfig(lightGun: MAMEDeviceAssignment(
            player1Index: legacyGuns.player1MouseIndex,
            player2Index: legacyGuns.player2MouseIndex
        ))
        return Step<MAMEMappingConfig?>(value: migrated, changed: true)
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
    private static func writeDefaults(
        fs: FileSystem,
        paths: AppPaths,
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig],
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig?
    ) -> AppConfig {
        let defaults = makeDefault(fs: fs, paths: paths, detectEmulators: detectEmulators, detectMAME: detectMAME)
        do {
            try defaults.save(fs: fs)
        } catch {
            NSLog("AppConfig: failed to save default config: %@", error.localizedDescription)
        }
        return defaults
    }

    /// Copies an unreadable/corrupt config aside before defaults replace it,
    /// so the user's settings remain recoverable.
    private static func quarantineConfig(data: Data?, at url: URL, fs: FileSystem) {
        CorruptFileQuarantine.quarantine(fileAt: url, data: data, fs: fs)
    }

    /// A fresh config for `paths`, which is also where it will be saved.
    /// Detection goes through the injected detectors so tests never probe
    /// the real machine.
    static func makeDefault(
        fs: FileSystem = DefaultFileSystem(),
        paths: AppPaths = .defaultPaths(),
        detectEmulators: @Sendable (FileSystem) -> [EmulatorConfig] = EmulatorDetector.detect,
        detectMAME: @Sendable (FileSystem) -> EmulatorConfig? = EmulatorDetector.mameConfig
    ) -> AppConfig {
        var emulators: [EmulatorConfig] = []

        // MAME.
        if let mame = detectMAME(fs) {
            emulators.append(mame)
        }

        // Console emulators found in /Applications and ~/Applications, with
        // game directories mined from each emulator's own config files.
        emulators += detectEmulators(fs)

        var config = AppConfig(
            emulators: emulators,
            disabledEmulatorIDs: [],
            setupCompleted: false,
            cabinetScreenIndex: 0,
            downloadArtwork: true,
            thumbnailSystems: Self.defaultThumbnailSystems,
            recoil: RecoilConfig(),
            sindenBorder: SindenBorderConfig(),
            gunMAME: nil,
            mameMappings: MAMEMappingConfig(),
            paths: paths,
            configDirectory: paths.supportDirectory
        )
        config.adoptFolders()
        return config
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
        "duckstation:psx": "Sony - PlayStation",
        "rpcs3:ps3": "Sony - PlayStation 3",
    ]

    private static func isExecutableFile(_ path: String, fs: FileSystem) -> Bool {
        var isDir: ObjCBool = false
        guard fs.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        return fs.isExecutableFile(atPath: path)
    }

    /// Writes config.plist to `configDirectory` (where it was loaded from),
    /// not to the relocatable `paths.supportDirectory`.
    func save(fs: FileSystem = DefaultFileSystem()) throws {
        try fs.createDirectory(at: configDirectory, withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        let data = try encoder.encode(self)
        try fs.writeData(data, to: Self.configFileURL(in: configDirectory), options: .atomic)
    }
}

extension AppConfig {
    /// Wraps a decodable so one broken element is dropped (and logged)
    /// instead of failing the array decode. Self-repair: a single damaged
    /// emulator entry cannot sink the whole config.
    private struct Failable<T: Decodable>: Decodable {
        let value: T?

        init(from decoder: Decoder) throws {
            do {
                value = try T(from: decoder)
            } catch {
                let path = decoder.codingPath.map(\.stringValue).joined(separator: ".")
                NSLog("AppConfig: dropping damaged %@ entry at \"%@\": %@", String(describing: T.self), path, String(describing: error))
                value = nil
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case emulators
        case disabledEmulatorIDs
        case platforms
        case consoleEmulators
        case setupCompleted
        case cabinetScreenIndex
        case downloadArtwork
        case pinSystemCursor
        case gunDaemonEnabled
        case gunCursorEnabled
        case hiddenControlChoiceIDs
        case gameTileCaptions
        case thumbnailSystems
        case metadataAgents
        case recoil
        case sindenBorder
        case gunMAME
        case mameMappings
        case reaperBindings
        case mamePortOverrides
        case gunCalibration
        case paths
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Tolerant decoding: a missing or damaged key falls back to its
        // default instead of failing the whole config. Self-repair keeps the
        // rest of the user's settings alive.
        let wrapped = container.decodeLenient([Failable<StoredEmulator>].self, forKey: .emulators) ?? []
        let stored = wrapped.compactMap(\.value)
        let storedPlatforms = container.decodeLenient([Failable<PlatformConfig>].self, forKey: .platforms)
        emulators = stored.map { storedPlatforms == nil ? $0.complete : $0.own }
        platforms = storedPlatforms?.compactMap(\.value).filter { !$0.key.isEmpty } ?? []
        disabledEmulatorIDs = container.decodeLenient([String].self, forKey: .disabledEmulatorIDs) ?? []
        consoleEmulators = container.decodeLenient([String: String].self, forKey: .consoleEmulators) ?? [:]
        // Configs written before the wizard existed have no key: they were
        // already set up, so default to complete.
        setupCompleted = container.decodeLenient(Bool.self, forKey: .setupCompleted) ?? true
        cabinetScreenIndex = container.decodeLenient(Int.self, forKey: .cabinetScreenIndex) ?? 0
        downloadArtwork = container.decodeLenient(Bool.self, forKey: .downloadArtwork) ?? true
        pinSystemCursor = container.decodeLenient(Bool.self, forKey: .pinSystemCursor) ?? true
        gunDaemonEnabled = container.decodeLenient(Bool.self, forKey: .gunDaemonEnabled) ?? false
        gunCursorEnabled = container.decodeLenient(Bool.self, forKey: .gunCursorEnabled) ?? false
        hiddenControlChoiceIDs = container.decodeLenient([String].self, forKey: .hiddenControlChoiceIDs) ?? []
        gameTileCaptions = container.decodeLenient(GameTileCaptions.self, forKey: .gameTileCaptions) ?? GameTileCaptions()
        thumbnailSystems = container.decodeLenient([String: String].self, forKey: .thumbnailSystems) ?? [:]
        metadataAgents = container.decodeLenient(MetadataAgentSettings.self, forKey: .metadataAgents) ?? MetadataAgentSettings()
        recoil = container.decodeLenient(RecoilConfig.self, forKey: .recoil)
        sindenBorder = container.decodeLenient(SindenBorderConfig.self, forKey: .sindenBorder)
        gunMAME = container.decodeLenient(GunMAMEConfig.self, forKey: .gunMAME)
        mameMappings = container.decodeLenient(MAMEMappingConfig.self, forKey: .mameMappings)
        reaperBindings = container.decodeLenient(ReaperBindingConfig.self, forKey: .reaperBindings)
        // Configs written before global port overrides existed have no key.
        mamePortOverrides = container.decodeLenient(MAMEPortOverrides.self, forKey: .mamePortOverrides) ?? MAMEPortOverrides()
        gunCalibration = container.decodeLenient([Int: GunCalibrationConfig].self, forKey: .gunCalibration)
        paths = container.decodeLenient(AppPaths.self, forKey: .paths) ?? .defaultPaths()
        // Written before platforms existed, or since by a Mamer that does
        // not know them: the emulators hold the folders.
        if storedPlatforms == nil { adoptFolders() }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let stored = zip(emulators, emulatorsWithPlatformFolders).map { StoredEmulator(own: $0, complete: $1) }
        try container.encode(stored, forKey: .emulators)
        try container.encode(platforms, forKey: .platforms)
        try container.encode(disabledEmulatorIDs, forKey: .disabledEmulatorIDs)
        if !consoleEmulators.isEmpty {
            try container.encode(consoleEmulators, forKey: .consoleEmulators)
        }
        try container.encode(setupCompleted, forKey: .setupCompleted)
        try container.encode(cabinetScreenIndex, forKey: .cabinetScreenIndex)
        try container.encode(downloadArtwork, forKey: .downloadArtwork)
        try container.encode(pinSystemCursor, forKey: .pinSystemCursor)
        try container.encode(gunDaemonEnabled, forKey: .gunDaemonEnabled)
        try container.encode(gunCursorEnabled, forKey: .gunCursorEnabled)
        try container.encode(hiddenControlChoiceIDs, forKey: .hiddenControlChoiceIDs)
        try container.encode(gameTileCaptions, forKey: .gameTileCaptions)
        try container.encode(thumbnailSystems, forKey: .thumbnailSystems)
        try container.encode(metadataAgents, forKey: .metadataAgents)
        try container.encodeIfPresent(recoil, forKey: .recoil)
        try container.encodeIfPresent(sindenBorder, forKey: .sindenBorder)
        try container.encodeIfPresent(mameMappings, forKey: .mameMappings)
        try container.encodeIfPresent(reaperBindings, forKey: .reaperBindings)
        if !mamePortOverrides.isEmpty {
            try container.encode(mamePortOverrides, forKey: .mamePortOverrides)
        }
        try container.encodeIfPresent(gunCalibration, forKey: .gunCalibration)
        // The legacy key is only written when the layered system is absent,
        // so configs saved by this version never double-store the guns.
        if mameMappings == nil {
            try container.encodeIfPresent(gunMAME, forKey: .gunMAME)
        }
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
