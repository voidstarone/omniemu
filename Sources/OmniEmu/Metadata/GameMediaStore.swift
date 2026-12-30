import Foundation

/// The pictures the user put into games' slots, on disk. Reads and writes
/// files: not for the main thread.
struct GameMediaStore: Sendable {
    /// Larger than on screen, so a picture still looks sharp enlarged.
    static let maximumPixels = 2400

    /// Covers have a folder of their own, where every list looks for them.
    let covers: ArtworkFileStore
    /// Holds a folder per other slot.
    let directory: URL
    let fs: FileSystem

    func pictures(in slot: MediaSlot, of game: GameIdentity) -> [Data] {
        files(in: slot, of: game).compactMap { try? fs.readData(from: $0) }
    }

    /// Replaces what the slot holds; nothing empties it.
    func set(_ pictures: [Data], in slot: MediaSlot, of game: GameIdentity) throws {
        let kept = try pictures.map { picture in
            guard let storable = ImageShrinker.storable(picture) else { throw GameMediaError.notAPicture }
            return ImageShrinker.shrunk(storable, to: Self.maximumPixels)
        }
        let store = store(for: slot)
        let old = files(in: slot, of: game).count
        for (index, picture) in kept.enumerated() {
            try store.write(picture, emulatorID: game.emulatorID, shortName: name(index, in: slot, of: game))
        }
        for index in kept.count ..< max(old, kept.count) {
            store.remove(emulatorID: game.emulatorID, shortName: name(index, in: slot, of: game))
        }
    }

    /// Gives a game's pictures to its new identity, slot by slot, unless that
    /// has some; true when any moved.
    func carry(_ move: GameDataMove) -> Bool {
        MediaSlot.allCases.map { slot in
            guard files(in: slot, of: move.to).isEmpty else { return false }
            let pictures = pictures(in: slot, of: move.from)
            guard !pictures.isEmpty else { return false }
            do {
                try set(pictures, in: slot, of: move.to)
                try set([], in: slot, of: move.from)
                return true
            } catch {
                NSLog("Media: cannot move the %@ of %@: %@", slot.rawValue, move.from.id, error.localizedDescription)
                return false
            }
        }.contains(true)
    }

    private func store(for slot: MediaSlot) -> ArtworkFileStore {
        slot == .boxFront
            ? covers
            : ArtworkFileStore(directory: directory.appendingPathComponent(slot.rawValue, isDirectory: true), fs: fs)
    }

    private func files(in slot: MediaSlot, of game: GameIdentity) -> [URL] {
        let store = store(for: slot)
        var files: [URL] = []
        while let file = store.existing(
            emulatorID: game.emulatorID, shortName: name(files.count, in: slot, of: game)
        ).first {
            files.append(file)
            if !slot.holdsSeveral { break }
        }
        return files
    }

    /// Several pictures are numbered files in a folder of the game's name.
    private func name(_ index: Int, in slot: MediaSlot, of game: GameIdentity) -> String {
        slot.holdsSeveral ? "\(game.shortName)/\(index)" : game.shortName
    }
}

enum GameMediaError: LocalizedError {
    case notAPicture
    case notAWraparound
    case cannotSplit

    var errorDescription: String? {
        switch self {
        case .notAPicture: String(localized: "That is not a picture OmniEmu can read.")
        case .notAWraparound: String(localized: "That picture is too narrow to be a back, spine and front in one.")
        case .cannotSplit: String(localized: "That picture cannot be split there.")
        }
    }
}
