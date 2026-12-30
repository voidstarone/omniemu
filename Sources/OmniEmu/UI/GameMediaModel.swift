import AppKit
import CoreTransferable
import Observation

/// What is dragged onto a slot.
enum MediaDrag: Equatable, Sendable {
    /// One of the pictures the editor shows.
    case item(UUID)
    /// From the Finder.
    case file(URL)
}

extension MediaDrag: Transferable {
    private enum TransferError: Error { case foreign }
    private static let prefix = "omniemu-media:"

    private var text: String {
        switch self {
        case .item(let id): Self.prefix + id.uuidString
        case .file(let url): url.absoluteString
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation { (url: URL) in
            guard url.isFileURL else { throw TransferError.foreign }
            return MediaDrag.file(url)
        }
        ProxyRepresentation(exporting: \.text) { (text: String) in
            guard text.hasPrefix(prefix), let id = UUID(uuidString: String(text.dropFirst(prefix.count))) else {
                throw TransferError.foreign
            }
            return MediaDrag.item(id)
        }
    }
}

/// State of Get Info's media editor: a game's slots, and the pictures there
/// are to put into them.
@MainActor
@Observable
final class GameMediaModel {
    struct Item: Identifiable {
        let id = UUID()
        let data: Data
        let thumbnail: NSImage
        /// Nil for pictures without a source: the user's own.
        var option: ArtworkOption?
    }

    /// A picture about to be split into a front or back and the spine.
    struct SplitDraft: Identifiable {
        let id = UUID()
        let slot: MediaSlot
        let picture: NSImage
        let usualSide: BoxSeam.Side
        /// Where the line starts, as a share of the width.
        let line: CGFloat
        fileprivate let data: Data
    }

    enum Source: Equatable { case automatic, chosen, leftEmpty }

    let game: GameDefinition
    /// Everything the sources have, as it is found.
    private(set) var available: [Item] = []
    private(set) var isSearching = true
    var errorMessage: String?

    private var chosen: [MediaSlot: [Item]] = [:]
    private var leftEmpty: Set<MediaSlot> = []
    private var automaticBox: [MediaSlot: Item] = [:]
    @ObservationIgnored private let editor: GameMediaEditing
    @ObservationIgnored private let files: FileSystem

    init(game: GameDefinition, editor: GameMediaEditing, files: FileSystem) {
        self.game = game
        self.editor = editor
        self.files = files
    }

    // MARK: - What to show

    func source(of slot: MediaSlot) -> Source {
        if chosen[slot] != nil { return .chosen }
        return leftEmpty.contains(slot) ? .leftEmpty : .automatic
    }

    /// What the slot shows, whoever put it there.
    func items(in slot: MediaSlot) -> [Item] {
        switch source(of: slot) {
        case .chosen: chosen[slot] ?? []
        case .leftEmpty: []
        case .automatic: automaticItems(in: slot)
        }
    }

    private func automaticItems(in slot: MediaSlot) -> [Item] {
        switch slot {
        case .boxFront, .boxBack, .boxSpine: return [automaticBox[slot]].compactMap { $0 }
        case .boxWrap: return []
        case .screenshots, .titleScreen, .flyer, .background:
            let fitting = available.filter { $0.option.map { slot.kinds.contains($0.kind) } ?? false }
            return slot.holdsSeveral ? fitting : Array(fitting.prefix(1))
        }
    }

    // MARK: - Loading

    /// Runs until every source has answered.
    func load() async {
        await reload()
        for await option in editor.availableMedia(for: game) {
            if let item = await Self.item(option.data, option: option) { available.append(item) }
        }
        isSearching = false
    }

    private func reload() async {
        let media = await editor.chosenMedia(for: game)
        let box = await editor.automaticBox(for: game)
        var chosen: [MediaSlot: [Item]] = [:]
        for (slot, pictures) in media.pictures {
            for picture in pictures {
                if let item = await Self.item(picture) { chosen[slot, default: []].append(item) }
            }
        }
        var sides: [MediaSlot: Item] = [:]
        for (slot, picture) in box { sides[slot] = await Self.item(picture) }
        self.chosen = chosen
        leftEmpty = media.leftEmpty
        automaticBox = sides
    }

    private static func item(_ data: Data, option: ArtworkOption? = nil) async -> Item? {
        let small = await BackgroundDiskWork.value { ImageShrinker.shrunk(data, to: 400) }
        return NSImage(data: small).map { Item(data: data, thumbnail: $0, option: option) }
    }

    // MARK: - Changing

    /// Adds to a slot for several pictures, replaces what is in others.
    @discardableResult
    func drop(_ drags: [MediaDrag], on slot: MediaSlot) async -> Bool {
        var pictures: [Data] = []
        for drag in drags {
            if let picture = await picture(drag) { pictures.append(picture) }
        }
        guard !pictures.isEmpty else {
            errorMessage = GameMediaError.notAPicture.localizedDescription
            return false
        }
        let present = slot.holdsSeveral ? items(in: slot).map(\.data) : []
        let added = pictures.filter { !present.contains($0) }
        guard !added.isEmpty else { return false }
        await change { [editor, game] in
            try await editor.setMedia(slot.holdsSeveral ? present + added : [added[0]], in: slot, for: game)
        }
        return true
    }

    /// Nil when the slot's pictures have no spine to split off.
    func splitDraft(of item: Item, in slot: MediaSlot) async -> SplitDraft? {
        guard let side = slot.spineSide else { return nil }
        let data = item.data
        // As large as it is kept, and the right way up.
        let picture = await BackgroundDiskWork.value { ImageShrinker.shrunk(data, to: GameMediaStore.maximumPixels) }
        guard let line = await editor.suggestedSplit(of: picture, in: slot, for: game),
              let image = NSImage(data: picture) else { return nil }
        return SplitDraft(slot: slot, picture: image, usualSide: side, line: line, data: picture)
    }

    func split(_ draft: SplitDraft, at line: CGFloat) async {
        await change { [editor, game] in try await editor.split(draft.data, at: line, in: draft.slot, for: game) }
    }

    func remove(_ item: Item, from slot: MediaSlot) async {
        let rest = items(in: slot).filter { $0.id != item.id }.map(\.data)
        await change { [editor, game] in
            if !rest.isEmpty {
                try await editor.setMedia(rest, in: slot, for: game)
            } else if slot.canBeLeftEmpty {
                try await editor.leaveEmpty(slot, for: game)
            } else {
                try await editor.useAutomatic(slot, for: game)
            }
        }
    }

    func leaveEmpty(_ slot: MediaSlot) async {
        await change { [editor, game] in try await editor.leaveEmpty(slot, for: game) }
    }

    func useAutomatic(_ slot: MediaSlot) async {
        await change { [editor, game] in try await editor.useAutomatic(slot, for: game) }
    }

    private func picture(_ drag: MediaDrag) async -> Data? {
        switch drag {
        case .item(let id):
            let shown = available + MediaSlot.allCases.flatMap { items(in: $0) }
            return shown.first { $0.id == id }?.data
        case .file(let url):
            return await BackgroundDiskWork.value { [files] in
                (try? files.readData(from: url)).flatMap(ImageShrinker.storable)
            }
        }
    }

    private func change(_ work: () async throws -> Void) async {
        do {
            try await work()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        await reload()
    }
}
