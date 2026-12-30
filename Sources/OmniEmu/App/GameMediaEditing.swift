import Foundation

/// What the user put into one game's slots.
struct ChosenMedia: Equatable, Sendable {
    /// Only slots with pictures.
    var pictures: [MediaSlot: [Data]] = [:]
    /// Slots to show nothing in, whatever the sources have.
    var leftEmpty: Set<MediaSlot> = []
    /// Slots whose picture the user took the spine off.
    var split: Set<MediaSlot> = []

    func isAutomatic(_ slot: MediaSlot) -> Bool { pictures[slot] == nil && !leftEmpty.contains(slot) }
}

/// Reads and changes what is in a game's slots, for Get Info.
@MainActor
protocol GameMediaEditing: AnyObject {
    func chosenMedia(for game: GameDefinition) async -> ChosenMedia
    /// The cover and box sides the game has unless others are chosen. The
    /// other slots fill themselves from `availableMedia`.
    func automaticBox(for game: GameDefinition) async -> [MediaSlot: Data]
    /// Every image the sources have for the game, as they are found.
    func availableMedia(for game: GameDefinition) -> AsyncStream<ArtworkOption>
    /// Fills the slot; a wraparound also fills the front, back and spine.
    func setMedia(_ pictures: [Data], in slot: MediaSlot, for game: GameDefinition) async throws
    /// Where to start the line that splits the slot's picture, as a share of
    /// its width; nil when it has no spine to split off.
    func suggestedSplit(of picture: Data, in slot: MediaSlot, for game: GameDefinition) async -> CGFloat?
    /// Cuts the picture along the line: the wide part goes into the slot, the
    /// narrow one becomes the spine.
    func split(_ picture: Data, at line: CGFloat, in slot: MediaSlot, for game: GameDefinition) async throws
    /// Shows nothing in the slot.
    func leaveEmpty(_ slot: MediaSlot, for game: GameDefinition) async throws
    /// Lets the sources fill the slot again.
    func useAutomatic(_ slot: MediaSlot, for game: GameDefinition) async throws
}

extension Notification.Name {
    /// Posted (on the main thread) when the pictures in a game's slots
    /// changed, with its id under "game".
    static let gameMediaChanged = Notification.Name("OmniEmuGameMediaChanged")
}

extension MetadataServices: GameMediaEditing {
    func chosenMedia(for game: GameDefinition) async -> ChosenMedia {
        let store = lookup.media
        let identity = GameIdentity(of: game)
        let pictures = await BackgroundDiskWork.value {
            MediaSlot.allCases.reduce(into: [MediaSlot: [Data]]()) { found, slot in
                let pictures = store.pictures(in: slot, of: identity)
                if !pictures.isEmpty { found[slot] = pictures }
            }
        }
        let overrides = infoOverrides.overrides(for: game.id)
        return ChosenMedia(
            pictures: pictures, leftEmpty: overrides.emptyMediaSlots ?? [], split: overrides.splitMediaSlots ?? []
        )
    }

    func automaticBox(for game: GameDefinition) async -> [MediaSlot: Data] {
        let resolver = lookup.resolver
        let fs = fs
        async let front = BackgroundDiskWork.value {
            resolver.url(emulatorID: game.emulatorID, shortName: game.shortName, parentShortName: game.cloneOf)
                .flatMap { try? fs.readData(from: $0) }
        }
        async let scans = lookup.boxScans.scans(for: agentQuery(for: game))
        let sides = await scans
        var box: [MediaSlot: Data] = [:]
        box[.boxFront] = await front
        box[.boxBack] = sides?.back
        box[.boxSpine] = sides?.spine
        return box
    }

    func availableMedia(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        lookup.gallery.options(for: artworkRequest(for: game))
    }

    func setMedia(_ pictures: [Data], in slot: MediaSlot, for game: GameDefinition) async throws {
        var changes: [MediaSlot: [Data]] = [slot: pictures]
        if slot == .boxWrap, let picture = pictures.first {
            guard let wrap = await Self.cut(picture, for: game) else { throw GameMediaError.notAWraparound }
            changes[.boxFront] = [wrap.front]
            changes[.boxBack] = [wrap.back]
            changes[.boxSpine] = [wrap.spine]
        }
        try await write(changes, for: game)
    }

    func suggestedSplit(of picture: Data, in slot: MediaSlot, for game: GameDefinition) async -> CGFloat? {
        guard let side = slot.spineSide else { return nil }
        let depth = GamePackaging.spineDepth(consoleKey: game.consoleKey)
        return await BackgroundDiskWork.value {
            BoxSplit.suggestedLine(for: picture, usualSide: side, spineDepth: depth)
        }
    }

    func split(_ picture: Data, at line: CGFloat, in slot: MediaSlot, for game: GameDefinition) async throws {
        guard let side = slot.spineSide,
              let split = await BackgroundDiskWork.value({ BoxSplit(cutting: picture, at: line, usualSide: side) })
        else { throw GameMediaError.cannotSplit }
        try await write([slot: [split.face], .boxSpine: [split.spine]], splitting: [slot], for: game)
    }

    func leaveEmpty(_ slot: MediaSlot, for game: GameDefinition) async throws {
        guard slot.canBeLeftEmpty else { return }
        try await write([slot: []], leavingEmpty: [slot], for: game)
    }

    /// Taking a wraparound out takes the sides cut from it along, but not
    /// the ones the user has replaced since.
    func useAutomatic(_ slot: MediaSlot, for game: GameDefinition) async throws {
        var changes: [MediaSlot: [Data]] = [slot: []]
        if slot == .boxWrap {
            let chosen = await chosenMedia(for: game).pictures
            if let picture = chosen[.boxWrap]?.first, let wrap = await Self.cut(picture, for: game) {
                let sides: [(MediaSlot, Data)] = [(.boxFront, wrap.front), (.boxBack, wrap.back), (.boxSpine, wrap.spine)]
                for (side, picture) in sides where chosen[side] == [picture] { changes[side] = [] }
            }
        }
        try await write(changes, for: game)
        // There may never have been a cover but the chosen one.
        if changes[.boxFront] == [] { await lookup.artworkFetcher.fetchMissing(for: [artworkRequest(for: game)]) }
    }

    /// The picture is cut as it is kept, so that cutting it again later gives
    /// the same sides.
    private static func cut(_ picture: Data, for game: GameDefinition) async -> BoxWrap? {
        let depth = GamePackaging.spineDepth(consoleKey: game.consoleKey)
        return await BackgroundDiskWork.value {
            ImageShrinker.storable(picture)
                .map { ImageShrinker.shrunk($0, to: GameMediaStore.maximumPixels) }
                .flatMap { BoxWrap(cutting: $0, spineDepth: depth) }
        }
    }

    private func write(
        _ slots: [MediaSlot: [Data]], leavingEmpty: Set<MediaSlot> = [], splitting: Set<MediaSlot> = [],
        for game: GameDefinition
    ) async throws {
        let store = lookup.media
        let identity = GameIdentity(of: game)
        let result = await BackgroundDiskWork.value {
            Result { for (slot, pictures) in slots { try store.set(pictures, in: slot, of: identity) } }
        }
        try result.get()
        var overrides = infoOverrides.overrides(for: game.id)
        let empty = (overrides.emptyMediaSlots ?? []).subtracting(slots.keys).union(leavingEmpty)
        overrides.emptyMediaSlots = empty.isEmpty ? nil : empty
        let split = (overrides.splitMediaSlots ?? []).subtracting(slots.keys).union(splitting)
        overrides.splitMediaSlots = split.isEmpty ? nil : split
        if overrides != infoOverrides.overrides(for: game.id) { infoOverrides.set(overrides, for: game.id) }
        if slots[.boxFront] != nil {
            lookup.resolver.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
            changes.artworkChanged(emulatorID: game.emulatorID, shortName: game.shortName)
        }
        changes.mediaChanged(gameID: game.id)
    }
}

/// What a game's page shows: the user's pictures, and the sources' in the
/// slots left to them.
extension MetadataServices: GamePictureFinding {
    func screens(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
        AsyncStream { continuation in
            let search = Task {
                let chosen = await chosenMedia(for: game)
                for slot in MediaSlot.page {
                    for picture in chosen.pictures[slot] ?? [] {
                        guard let kind = slot.kinds.first else { continue }
                        continuation.yield(ArtworkOption(sourceName: "", kind: kind, data: picture))
                    }
                }
                let automatic = (MediaSlot.page + [.background]).filter(chosen.isAutomatic)
                let kinds = automatic.reduce(into: Set<ArtworkKind>()) { $0.formUnion($1.kinds) }
                if !kinds.isEmpty {
                    for await option in lookup.gallery.options(for: artworkRequest(for: game), kinds: kinds) {
                        continuation.yield(option)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in search.cancel() }
        }
    }

    func backdropChoice(for game: GameDefinition) async -> BackdropChoice {
        let chosen = await chosenMedia(for: game)
        if let picture = chosen.pictures[.background]?.first { return .picture(picture) }
        return chosen.leftEmpty.contains(.background) ? .nothing : .automatic
    }
}

extension MetadataServices: BoxScanFinding {
    func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans? {
        let chosen = await chosenMedia(for: game)
        var scans = BoxScans(back: chosen.pictures[.boxBack]?.first, spine: chosen.pictures[.boxSpine]?.first)
        if chosen.isAutomatic(.boxBack) || chosen.isAutomatic(.boxSpine) {
            let found = await lookup.boxScans.scans(for: agentQuery(for: game))
            if chosen.isAutomatic(.boxBack) { scans.back = found?.back }
            if chosen.isAutomatic(.boxSpine) { scans.spine = found?.spine }
        }
        guard scans != BoxScans() else { return nil }
        // The user's own line stands.
        guard let backLayout, !chosen.split.contains(.boxBack) else { return scans }
        let fillsSpine = chosen.isAutomatic(.boxSpine)
        return await BackgroundDiskWork.value { [scans] in scans.separated(by: backLayout, fillsSpine: fillsSpine) }
    }
}
