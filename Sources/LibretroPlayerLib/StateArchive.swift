import Foundation
import PlayerControl

/// How save states are kept on disk: compressed, because some cores hand
/// out a buffer of a hundred megabytes that is mostly empty.
enum StateArchive {
    /// The compressed machine alone.
    private static let marker = Data("MAMERST1".utf8)
    /// The same after the length of the notes, a byte, and the notes as JSON.
    private static let notedMarker = Data("MAMERST2".utf8)

    /// What else there is to know.
    private struct Notes: Codable {
        var timer: RunTimer?
        var disc: Int?
    }

    static func pack(_ state: KeptState) throws -> Data {
        // LZ4 keeps up with the game; stronger methods would make it stutter.
        let machine = try (state.machine as NSData).compressed(using: .lz4) as Data
        guard state.timer != nil || state.disc != nil else { return marker + machine }
        let notes = try JSONEncoder().encode(Notes(timer: state.timer, disc: state.disc))
        guard let length = UInt8(exactly: notes.count) else { throw CocoaError(.fileWriteUnknown) }
        return notedMarker + [length] + notes + machine
    }

    /// States written before they were compressed come back as they are.
    static func unpack(_ file: Data) throws -> KeptState {
        if file.starts(with: marker) { return KeptState(machine: try decompress(file.dropFirst(marker.count))) }
        guard file.starts(with: notedMarker) else { return KeptState(machine: file) }
        let rest = file.dropFirst(notedMarker.count)
        guard let length = rest.first.map(Int.init), rest.count > length else { throw CocoaError(.fileReadCorruptFile) }
        let notes = try JSONDecoder().decode(Notes.self, from: rest.dropFirst().prefix(length))
        return KeptState(machine: try decompress(rest.dropFirst(1 + length)), timer: notes.timer, disc: notes.disc)
    }

    private static func decompress(_ machine: Data) throws -> Data {
        try (Data(machine) as NSData).decompressed(using: .lz4) as Data
    }
}
