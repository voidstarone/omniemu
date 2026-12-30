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
    private(set) var systemTitle: String
    /// Backend that launches this game.
    let emulatorID: String
    /// The media file on disk the launch boots.
    private(set) var mediaURL: URL
    /// Console disc serial (e.g. "SLUS-20915"), when the media or its file
    /// name carries one. Powers light-gun detection and title lookups;
    /// nil for backends and formats that have no serial.
    private(set) var serial: String?
    /// The name the launcher hands the emulator (the MAME set name). The
    /// listing keeps `shortName` as its identity while Get Info may pick
    /// another copy to boot.
    private(set) var launchName: String
    /// The file the listing boots unless Get Info chose another; never
    /// persisted, it is `mediaURL` before any choice is applied.
    let defaultMediaURL: URL
    /// Every disc and copy this one listing stands for, when the library
    /// grouped several files into it; empty for a single file.
    let media: [GameMedia]
    /// Console grouping for the filter sidebar, backend-independent so the
    /// same platform groups together across emulators ("ps2", "arcade").
    let consoleKey: String
    /// Human readable console label ("PlayStation 2", "Arcade").
    private(set) var consoleTitle: String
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
    /// Most players at once, never above `playerLimit`; nil when no source
    /// says.
    let players: Int?
    /// Most players the console has controller ports for in this game, when
    /// known. Sources also count people taking turns (Point Blank: 8).
    let playerLimit: Int?
    /// How many coin switches an arcade machine has; nil when no source says.
    let coinSwitches: Int?
    /// The user's Get Info controller choice, when one exists. Authoritative
    /// for `controllerKinds`: the buckets are not re-derived from `controls`
    /// (several kinds share one raw control type, so that round trip is
    /// lossy) and the genre/console defaults are not added back.
    let controllerKindsOverride: Set<ControllerKind>?
    var isFavorite: Bool = false
    /// True when the user dragged this file into the library. It lists on
    /// its own, never grouped with or deduplicated against other copies.
    var isManual: Bool = false
    /// False when the media lives on a volume that is not currently mounted.
    /// Unavailable games stay in the list (from the persisted cache), shown
    /// greyed out and not launchable.
    var available: Bool = true
    /// The user's Get Info title. Layered in memory from the overrides,
    /// never persisted with the library: `title` stays the game's own
    /// title, which the metadata lookups use.
    private(set) var customTitle: String?
    /// The user's Get Info sort title; layered like `customTitle`.
    private(set) var customSortTitle: String?
    /// The user's words for the marquee of the game's cabinet; layered like
    /// `customTitle`.
    private(set) var marqueeText: String?

    /// Runs once for each of two players, on the boards of its
    /// `LinkedCabinet`. Chosen for each launch, never persisted.
    private(set) var isPlayedLinked = false

    /// The title every screen shows: the user's custom title, else the
    /// game's own.
    var displayTitle: String { customTitle ?? title }

    /// What the library orders the game by (`GameTitleOrder`): the user's
    /// sort title, else the displayed title.
    var sortTitle: String { customSortTitle ?? displayTitle }

    /// True when the user's titles may place the game elsewhere than its
    /// own title would.
    var hasCustomTitleOrder: Bool { customTitle != nil || customSortTitle != nil }

    /// Globally unique id across emulators. A dragged-in file is keyed by
    /// its path, so it never collides with a scanned copy of the same set.
    var id: String {
        isManual ? "\(emulatorID):\(shortName)@\(defaultMediaURL.path)" : "\(emulatorID):\(shortName)"
    }

    /// `shortName` without the console that emulators of several consoles put
    /// before it: for an arcade game, the name of its set.
    var setName: String {
        let prefix = consoleKey + "/"
        return shortName.hasPrefix(prefix) ? String(shortName.dropFirst(prefix.count)) : shortName
    }

    /// What Get Info can choose to boot: the grouped discs and copies, or
    /// just this entry's own file.
    var mediaChoices: [GameMedia] {
        media.isEmpty ? [ownMedia] : media
    }

    /// This entry's own file as a choice.
    var ownMedia: GameMedia {
        GameMedia(
            url: mediaURL,
            launchName: launchName,
            serial: serial,
            title: title,
            disc: DiscNaming.discNumber(in: mediaURL.lastPathComponent)
        )
    }

    /// This listing booting `choice` instead of its default file. The
    /// identity (id, title, artwork) stays the listing's own.
    func booting(_ choice: GameMedia) -> GameDefinition {
        var copy = self
        copy.mediaURL = choice.url
        copy.serial = choice.serial
        copy.launchName = choice.launchName
        return copy
    }

    /// The same game launched for two players at linked boards.
    func playedLinked() -> GameDefinition {
        var copy = self
        copy.isPlayedLinked = true
        return copy
    }

    /// What a place saved in the game is kept under: the linked boards run
    /// in a core of their own, which cannot continue the other's.
    var savedPlaceID: String { isPlayedLinked ? "\(id)#linked" : id }

    /// The same game opened from a copy of its file.
    func loading(from url: URL) -> GameDefinition {
        var copy = self
        copy.mediaURL = url
        return copy
    }

    /// This game with its console under the name `names` has for it. For the
    /// screen only: the library stores the catalog's titles.
    func named(by names: ConsoleNames) -> GameDefinition {
        let name = names.name(of: ConsoleCatalog.Console(key: consoleKey, title: consoleTitle))
        guard name != consoleTitle else { return self }
        var copy = self
        copy.consoleTitle = name
        if systemTitle == consoleTitle { copy.systemTitle = name }
        return copy
    }

    /// One listing standing for `media`, keeping this entry's identity
    /// and a title without disc marker.
    func grouping(_ media: [GameMedia], title: String) -> GameDefinition {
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
            launchName: launchName,
            media: media.count > 1 ? media : [],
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
            players: players,
            playerLimit: playerLimit,
            coinSwitches: coinSwitches,
            controllerKindsOverride: controllerKindsOverride,
            isFavorite: isFavorite,
            isManual: isManual,
            available: available
        )
    }

    /// Coarse genre bucket used by the filter facets.
    var genreBucket: String { GameGenre.bucket(for: genre) }

    /// The filter choice this game counts under.
    var playerCount: PlayerCount { PlayerCount(maxPlayers: players) }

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

    /// This game shown as `customTitle` and sorted as `sortTitle`; nil,
    /// empty or blank values fall back to the game's own title.
    func titled(_ customTitle: String?, sortTitle: String?) -> GameDefinition {
        var copy = self
        copy.customTitle = Self.nonBlank(customTitle)
        copy.customSortTitle = Self.nonBlank(sortTitle)
        return copy
    }

    /// This game with `text` on its cabinet's marquee; the usual words when
    /// it is nil, empty or blank.
    func withMarquee(_ text: String?) -> GameDefinition {
        var copy = self
        copy.marqueeText = Self.nonBlank(text)
        return copy
    }

    private static func nonBlank(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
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
        let layered = replacing(
            year: overrides.year ?? year,
            publisher: publisher,
            genre: overrides.genre ?? genre,
            isLightGun: effectiveLightGun,
            controls: effectiveControls,
            buttons: effectiveButtons,
            players: players,
            controllerKindsOverride: overrides.controllerKinds ?? controllerKindsOverride
        ).titled(overrides.customTitle ?? customTitle, sortTitle: overrides.sortTitle ?? customSortTitle)
            .withMarquee(overrides.marqueeText ?? marqueeText)
        // Booting last: rebuilding the copy resets the default file.
        guard let path = overrides.mediaPath, let choice = choice(at: path) else { return layered }
        return layered.booting(choice)
    }

    /// What the user chose, also when only another copy of that file is listed
    /// now: one on this Mac takes the place of one on a share.
    private func choice(at path: String) -> GameMedia? {
        func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }
        return mediaChoices.first { $0.url.path == path }
            ?? mediaChoices.first { stem($0.url) == stem(URL(fileURLWithPath: path)) }
    }

    /// Returns this game with the fields its emulator left empty taken
    /// from agent metadata. The emulator's own values win, except that the
    /// higher player count does: a database that is wrong about it has
    /// missed a multiplayer mode (DuckStation lists Point Blank 2 as 1).
    func filling(from metadata: GameMetadata) -> GameDefinition {
        guard !metadata.isEmpty else { return self }
        return replacing(
            year: year ?? metadata.year,
            publisher: publisher ?? metadata.publisher,
            genre: genre ?? metadata.genre,
            isLightGun: isLightGun,
            controls: controls,
            buttons: buttons,
            players: [players, metadata.players].compactMap { $0 }.max(),
            controllerKindsOverride: controllerKindsOverride
        )
    }

    /// A copy with the layerable fields replaced; identity, media,
    /// launch data and the user's own texts are kept.
    private func replacing(
        year: String?,
        publisher: String?,
        genre: String?,
        isLightGun: Bool,
        controls: [String],
        buttons: Int,
        players: Int?,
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
            launchName: launchName,
            media: media,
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
            players: players,
            playerLimit: playerLimit,
            coinSwitches: coinSwitches,
            controllerKindsOverride: controllerKindsOverride,
            isFavorite: isFavorite,
            isManual: isManual,
            available: available
        ).titled(customTitle, sortTitle: customSortTitle).withMarquee(marqueeText)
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
        launchName: String? = nil,
        media: [GameMedia] = [],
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
        players: Int? = nil,
        playerLimit: Int? = nil,
        coinSwitches: Int? = nil,
        controllerKindsOverride: Set<ControllerKind>? = nil,
        isFavorite: Bool = false,
        isManual: Bool = false,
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
        self.defaultMediaURL = mediaURL
        self.serial = serial
        self.launchName = launchName ?? shortName
        self.media = media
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
        self.players = players.map { min($0, playerLimit ?? $0) }
        self.playerLimit = playerLimit
        self.coinSwitches = coinSwitches
        self.controllerKindsOverride = controllerKindsOverride
        self.isFavorite = isFavorite
        self.isManual = isManual
        self.available = available
    }

    // Caches written before genre/controls/buttons existed decode with
    // empty facet data instead of failing; a scan repopulates the fields.
    private enum CodingKeys: String, CodingKey {
        case shortName, title, year, publisher, systemKey, systemTitle
        case emulatorID, mediaURL, serial, launchName, media, consoleKey, consoleTitle, launchHints
        case isLightGun, isBios, cloneOf, cloneOfTitle
        case genre, controls, buttons, players, playerLimit, coinSwitches, controllerKindsOverride, isFavorite, isManual, available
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
        defaultMediaURL = mediaURL
        serial = try container.decodeIfPresent(String.self, forKey: .serial)
        launchName = try container.decodeIfPresent(String.self, forKey: .launchName) ?? shortName
        media = try container.decodeIfPresent([GameMedia].self, forKey: .media) ?? []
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
        players = try container.decodeIfPresent(Int.self, forKey: .players)
        playerLimit = try container.decodeIfPresent(Int.self, forKey: .playerLimit)
        coinSwitches = try container.decodeIfPresent(Int.self, forKey: .coinSwitches)
        controllerKindsOverride = try container.decodeIfPresent(Set<ControllerKind>.self, forKey: .controllerKindsOverride)
        isFavorite = try container.decode(Bool.self, forKey: .isFavorite)
        isManual = try container.decodeIfPresent(Bool.self, forKey: .isManual) ?? false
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
        try container.encode(launchName, forKey: .launchName)
        try container.encode(media, forKey: .media)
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
        try container.encodeIfPresent(players, forKey: .players)
        try container.encodeIfPresent(playerLimit, forKey: .playerLimit)
        try container.encodeIfPresent(coinSwitches, forKey: .coinSwitches)
        try container.encodeIfPresent(controllerKindsOverride, forKey: .controllerKindsOverride)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encode(isManual, forKey: .isManual)
        try container.encode(available, forKey: .available)
    }

    /// Stored with the library; `ConsoleNames` has what the screen shows.
    static let unknownSystem = "Unknown"

    static func orphan(emulatorID: String, mediaURL: URL, systemTitle: String = unknownSystem, displayName: String? = nil) -> GameDefinition {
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
        guard !key.isEmpty else { return unknownSystem }
        let upper = key.prefix(1).uppercased() + key.dropFirst()
        return upper.replacingOccurrences(of: "_", with: " ")
    }
}
