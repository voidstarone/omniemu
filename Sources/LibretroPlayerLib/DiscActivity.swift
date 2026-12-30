import Foundation
import PlayerControl

/// What a console's disc drive and film decoder do at one moment.
struct DiscActivity: Equatable {
    /// Reading a program's data, not music or a film's sound.
    var readsData: Bool
    /// Changes whenever the decoder has worked.
    var filmDecoder: UInt64
}

/// Finds that in a save state.
protocol DiscActivityReading {
    func activity(in state: UnsafeRawBufferPointer) -> DiscActivity?
}

extension DiscActivityKind {
    var reader: DiscActivityReading {
        switch self {
        case .beetlePSX: BeetlePSXActivityReader()
        }
    }
}

/// Beetle PSX writes sections of named values: 32 bytes of name and the
/// length, then for each value the length of its name, the name, its length
/// and its bytes. A state of an unknown make tells nothing.
struct BeetlePSXActivityReader: DiscActivityReading {
    private static let headerLength = 32
    private static let nameLength = 32
    /// "Send ADPCM to the sound chip" in the drive's mode.
    private static let playsSound: UInt8 = 0x40
    /// Counts on whether or not a film plays.
    private static let clock = Array("ClockCounter".utf8)

    func activity(in state: UnsafeRawBufferPointer) -> DiscActivity? {
        guard let drive = section("CDC", in: state), let decoder = section("MDEC", in: state) else { return nil }
        var status: Int32?, mode: UInt8?
        forEachValue(in: drive) { name, value in
            if name.elementsEqual("cdc->DriveStatus".utf8), value.count == 4 { status = value.loadUnaligned(as: Int32.self) }
            if name.elementsEqual("cdc->Mode".utf8) { mode = value.first }
        }
        guard let status, let mode else { return nil }
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        forEachValue(in: decoder) { name, value in
            guard !name.elementsEqual(Self.clock) else { return }
            for byte in value { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        }
        // Above zero the drive seeks, plays or reads.
        return DiscActivity(readsData: status > 0 && mode & Self.playsSound == 0, filmDecoder: hash)
    }

    /// They follow one another after a header.
    private func section(_ name: String, in state: UnsafeRawBufferPointer) -> UnsafeRawBufferPointer? {
        let key = Array(name.utf8) + [UInt8](repeating: 0, count: Self.nameLength - name.utf8.count)
        var offset = Self.headerLength
        while offset < state.count, state[offset] != 0, let length = length(at: offset + Self.nameLength, in: state) {
            let content = (offset + Self.nameLength + 4) ..< (offset + Self.nameLength + 4 + length)
            guard content.upperBound <= state.count else { return nil }
            if state[offset ..< offset + Self.nameLength].elementsEqual(key) {
                return UnsafeRawBufferPointer(rebasing: state[content])
            }
            offset = content.upperBound
        }
        return nil
    }

    private func forEachValue(
        in section: UnsafeRawBufferPointer, _ body: (_ name: UnsafeRawBufferPointer, _ value: UnsafeRawBufferPointer) -> Void
    ) {
        var offset = 0
        while offset < section.count {
            let name = (offset + 1) ..< (offset + 1 + Int(section[offset]))
            guard let length = length(at: name.upperBound, in: section) else { return }
            let value = (name.upperBound + 4) ..< (name.upperBound + 4 + length)
            guard value.upperBound <= section.count else { return }
            body(UnsafeRawBufferPointer(rebasing: section[name]), UnsafeRawBufferPointer(rebasing: section[value]))
            offset = value.upperBound
        }
    }

    private func length(at offset: Int, in data: UnsafeRawBufferPointer) -> Int? {
        guard offset + 4 <= data.count else { return nil }
        return Int(UInt32(littleEndian: data.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
    }
}
