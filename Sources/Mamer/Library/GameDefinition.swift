import Foundation

/// One playable game across any emulator backend. Backend-agnostic; providers
/// (MAME, PCSX2, ...) build instances of this from their own metadata.
struct GameDefinition: Identifiable, Hashable, Codable, Sendable {
    /// Unique within the emulator backend (rom set name, iso name, ...).
    let shortName: String
    let title: String
    let year: String?
    let publisher: String?
    /// Grouping key, namespaced per emulator to avoid collisions, e.g.
    /// "mame:neogeo", "pcsx2:ps2".
    let systemKey: String
    /// Human readable group label.
    let systemTitle: String
    /// Backend that launches this game.
    let emulatorID: String
    /// The media file on disk.
    let mediaURL: URL
    /// Console disc serial (e.g. "SLUS-20915"), when the media or its file
    /// name carries one. Powers light-gun detection and title lookups;
    /// nil for backends and formats that have no serial.
    let serial: String?
    /// Console grouping for the filter sidebar, backend-independent so the
    /// same platform groups together across emulators ("ps2", "arcade").
    let consoleKey: String
    /// Human readable console label ("PlayStation 2", "Arcade").
    let consoleTitle: String
    /// Backend-specific launch hints, e.g. the RetroArch core path.
    let launchHints: [String: String]
    /// True when the game declares lightgun controls (from emulator metadata).
    let isLightGun: Bool
    /// True when this is a BIOS rom set, not a playable game.
    let isBios: Bool
    /// Parent set name when this is a MAME clone. Artwork lookups fall back
    /// to the parent, whose artwork is far more likely to exist.
    let cloneOf: String?
    /// Parent set title, used as an extra artwork download name candidate.
    let cloneOfTitle: String?
    /// Raw emulator category (MAME "Fighter / Versus"); nil when the backend
    /// provides none.
    let genre: String?
    /// Raw control types (MAME "joy8way", "dial", "lightgun", ...).
    let controls: [String]
    /// Highest button count across all inputs; used for fight-pad detection.
    let buttons: Int
    /// The user's Get Info controller choice, when one exists. Authoritative
    /// for `controllerKinds`: the buckets are not re-derived from `controls`
    /// (several kinds share one raw control type, so that round trip is
    /// lossy) and the genre/console defaults are not added back.
    let controllerKindsOverride: Set<ControllerKind>?
    var isFavorite: Bool = false
    /// False when the media lives on a volume that is not currently mounted.
    /// Unavailable games stay in the list (from the persisted cache), shown
    /// greyed out and not launchable.
    var available: Bool = true

    /// Globally unique id across emulators.
    var id: String { "\(emulatorID):\(shortName)" }

    /// Coarse genre bucket used by the filter facets.
    var genreBucket: String { GameGenre.bucket(for: genre) }

    /// Coarse controller buckets derived from raw controls and button count.
    /// The light-gun flag also adds the Light Gun bucket: console backends
    /// set it from curated catalogs and have no raw control strings.
    /// Fighting games always earn the Fight Stick bucket — the genre is the
    /// signal, so low-button fighters (Neo Geo) and console fighters with
    /// genre metadata join too. Console-style platforms (everything not
    /// the arcade) default to the Gamepad bucket, since the pad is the
    /// controller their games run on. A Get Info override replaces all of
    /// that.
    var controllerKinds: Set<ControllerKind> {
        if let controllerKindsOverride {
            return controllerKindsOverride
        }
        var kinds = ControllerKind.kinds(controls: controls, buttons: buttons)
        if genreBucket == GameGenre.fighting {
            kinds.insert(.fightPad)
        }
        if isLightGun {
            kinds.insert(.lightGun)
        }
        if consoleKey != "arcade" {
            kinds.insert(.gamepad)
        }
        return kinds
    }

    /// "1984" -> "1980s"; nil when the year is missing or unusable.
    var decade: String? {
        guard let year else { return nil }
        let digits = year.prefix { $0.isNumber && $0.isASCII }
        guard digits.count >= 3, let hundreds = Int(digits.prefix(3)) else { return nil }
        return "\(hundreds)0s"
    }

    /// Returns this game with the user's Get Info overrides applied. Nil
    /// override fields keep the emulator metadata values.
    func applying(_ overrides: GameInfoOverrides) -> GameDefinition {
        var effectiveControls = controls
        var effectiveButtons = buttons
        var effectiveLightGun = isLightGun
        if let kinds = overrides.controllerKinds {
            effectiveControls = kinds.map(\.rawControlType).sorted()
            if kinds.contains(.fightPad) {
                effectiveButtons = max(buttons, 6)
            }
            effectiveLightGun = kinds.contains(.lightGun)
        }
        return replacing(
            year: overrides.year ?? year,
            publisher: publisher,
            genre: overrides.genre ?? genre,
            isLightGun: effectiveLightGun,
            controls: effectiveControls,
            buttons: effectiveButtons,
            controllerKindsOverride: overrides.controllerKinds ?? controllerKindsOverride
        )
    }

    /// Returns this game with the fields its emulator left empty taken
    /// from agent metadata. The emulator's own values always win.
    func filling(from metadata: GameMetadata) -> GameDefinition {
        guard !metadata.isEmpty else { return self }
        return replacing(
            year: year ?? metadata.year,
            publisher: publisher ?? metadata.publisher,
            genre: genre ?? metadata.genre,
            isLightGun: isLightGun,
            controls: controls,
            buttons: buttons,
            controllerKindsOverride: controllerKindsOverride
        )
    }

    /// A copy with the layerable fields replaced; identity, media and
    /// launch data are never layered.
    private func replacing(
        year: String?,
        publisher: String?,
        genre: String?,
        isLightGun: Bool,
        controls: [String],
        buttons: Int,
        controllerKindsOverride: Set<ControllerKind>?
    ) -> GameDefinition {
        GameDefinition(
            shortName: shortName,
            title: title,
            year: year,
            publisher: publisher,
            systemKey: systemKey,
            systemTitle: systemTitle,
            emulatorID: emulatorID,
            mediaURL: mediaURL,
            serial: serial,
            consoleKey: consoleKey,
            consoleTitle: consoleTitle,
            launchHints: launchHints,
            isLightGun: isLightGun,
            isBios: isBios,
            cloneOf: cloneOf,
            cloneOfTitle: cloneOfTitle,
            genre: genre,
            controls: controls,
            buttons: buttons,
            controllerKindsOverride: controllerKindsOverride,
            isFavorite: isFavorite,
            available: available
        )
    }

    init(
        shortName: String,
        title: String,
        year: String?,
        publisher: String?,
        systemKey: String,
        systemTitle: String,
        emulatorID: String,
        mediaURL: URL,
        serial: String? = nil,
        consoleKey: String? = nil,
        consoleTitle: String? = nil,
        launchHints: [String: String] = [:],
        isLightGun: Bool = false,
        isBios: Bool = false,
        cloneOf: String? = nil,
        cloneOfTitle: String? = nil,
        genre: String? = nil,
        controls: [String] = [],
        buttons: Int = 0,
        controllerKindsOverride: Set<ControllerKind>? = nil,
        isFavorite: Bool = false,
        available: Bool = true
    ) {
        self.shortName = shortName
        self.title = title
        self.year = year
        self.publisher = publisher
        self.systemKey = systemKey
        self.systemTitle = systemTitle
        self.emulatorID = emulatorID
        self.mediaURL = mediaURL
        self.serial = serial
        self.consoleKey = consoleKey ?? systemKey
        self.consoleTitle = consoleTitle ?? systemTitle
        self.launchHints = launchHints
        self.isLightGun = isLightGun
        self.isBios = isBios
        self.cloneOf = cloneOf
        self.cloneOfTitle = cloneOfTitle
        self.genre = genre
        self.controls = controls
        self.buttons = buttons
        self.controllerKindsOverride = controllerKindsOverride
        self.isFavorite = isFavorite
        self.available = available
    }

    // Caches written before genre/controls/buttons existed decode with
    // empty facet data instead of failing; a scan repopulates the fields.
    private enum CodingKeys: String, CodingKey {
        case shortName, title, year, publisher, systemKey, systemTitle
        case emulatorID, mediaURL, serial, consoleKey, consoleTitle, launchHints
        case isLightGun, isBios, cloneOf, cloneOfTitle
        case genre, controls, buttons, controllerKindsOverride, isFavorite, available
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shortName = try container.decode(String.self, forKey: .shortName)
        title = try container.decode(String.self, forKey: .title)
        year = try container.decodeIfPresent(String.self, forKey: .year)
        publisher = try container.decodeIfPresent(String.self, forKey: .publisher)
        systemKey = try container.decode(String.self, forKey: .systemKey)
        systemTitle = try container.decode(String.self, forKey: .systemTitle)
        emulatorID = try container.decode(String.self, forKey: .emulatorID)
        mediaURL = try container.decode(URL.self, forKey: .mediaURL)
        serial = try container.decodeIfPresent(String.self, forKey: .serial)
        consoleKey = try container.decodeIfPresent(String.self, forKey: .consoleKey) ?? systemKey
        consoleTitle = try container.decodeIfPresent(String.self, forKey: .consoleTitle) ?? systemTitle
        launchHints = try container.decodeIfPresent([String: String].self, forKey: .launchHints) ?? [:]
        isLightGun = try container.decode(Bool.self, forKey: .isLightGun)
        isBios = try container.decode(Bool.self, forKey: .isBios)
        cloneOf = try container.decodeIfPresent(String.self, forKey: .cloneOf)
        cloneOfTitle = try container.decodeIfPresent(String.self, forKey: .cloneOfTitle)
        genre = try container.decodeIfPresent(String.self, forKey: .genre)
        controls = try container.decodeIfPresent([String].self, forKey: .controls) ?? []
        buttons = try container.decodeIfPresent(Int.self, forKey: .buttons) ?? 0
        controllerKindsOverride = try container.decodeIfPresent(Set<ControllerKind>.self, forKey: .controllerKindsOverride)
        isFavorite = try container.decode(Bool.self, forKey: .isFavorite)
        available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(shortName, forKey: .shortName)
        try container.encode(title, forKey: .title)
        try container.encode(year, forKey: .year)
        try container.encode(publisher, forKey: .publisher)
        try container.encode(systemKey, forKey: .systemKey)
        try container.encode(systemTitle, forKey: .systemTitle)
        try container.encode(emulatorID, forKey: .emulatorID)
        try container.encode(mediaURL, forKey: .mediaURL)
        try container.encode(serial, forKey: .serial)
        try container.encode(consoleKey, forKey: .consoleKey)
        try container.encode(consoleTitle, forKey: .consoleTitle)
        try container.encode(launchHints, forKey: .launchHints)
        try container.encode(isLightGun, forKey: .isLightGun)
        try container.encode(isBios, forKey: .isBios)
        try container.encode(cloneOf, forKey: .cloneOf)
        try container.encode(cloneOfTitle, forKey: .cloneOfTitle)
        try container.encode(genre, forKey: .genre)
        try container.encode(controls, forKey: .controls)
        try container.encode(buttons, forKey: .buttons)
        try container.encodeIfPresent(controllerKindsOverride, forKey: .controllerKindsOverride)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encode(available, forKey: .available)
    }

    static func orphan(emulatorID: String, mediaURL: URL, systemTitle: String = "Unknown", displayName: String? = nil) -> GameDefinition {
        let name = displayName ?? mediaURL.deletingPathExtension().lastPathComponent
        return GameDefinition(
            shortName: name,
            title: name,
            year: nil,
            publisher: nil,
            systemKey: "\(emulatorID):unknown",
            systemTitle: systemTitle,
            emulatorID: emulatorID,
            mediaURL: mediaURL
        )
    }

    /// Strips browser duplicate-download suffixes ("hotd(1).zip", "hotd (2)")
    /// down to the real set name, so metadata and artwork lookups succeed.
    /// Returns nil when the name has no such suffix.
    static func duplicateStripped(_ name: String) -> String? {
        var current = name
        var result: String?
        while let match = current.firstMatch(of: /^(.*?)\s*\(\d+\)$/) {
            let base = String(match.1).trimmingCharacters(in: .whitespaces)
            guard !base.isEmpty else { break }
            result = base
            current = base
        }
        return result
    }

    static func prettySystem(_ key: String) -> String {
        guard !key.isEmpty else { return "Unknown" }
        let upper = key.prefix(1).uppercased() + key.dropFirst()
        return upper.replacingOccurrences(of: "_", with: " ")
    }
}
