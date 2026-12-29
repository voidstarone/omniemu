import Foundation

/// Changes where an executable looks for its libraries.
protocol LibraryPathRewriting: Sendable {
    /// Replaces the run path `old` with `new`, which may not be longer.
    func rewrite(_ old: String, to new: String, in executable: URL) throws
}

/// Edits the file itself, as `install_name_tool` does; that comes only with
/// Xcode. The edit breaks the signature every arm64 program needs, so the
/// file is signed anew, ad hoc as before.
struct LibraryPathRewriterImpl: LibraryPathRewriting {
    let files: FileSystem
    let runner: ProcessRunner

    func rewrite(_ old: String, to new: String, in executable: URL) throws {
        var program = try files.readData(from: executable)
        guard MachORunPath.replace(old, with: new, in: &program) else {
            throw EmulatorInstallError("\(executable.lastPathComponent) does not look for its libraries in \(old)")
        }
        // Not atomic: that would lose the permission to run it.
        try files.writeData(program, to: executable, options: [])
        let result = try runner.run(ProcessRequest(
            executable: "/usr/bin/codesign", arguments: ["--force", "--sign", "-", executable.path], timeout: 300
        ))
        guard result.succeeded else {
            throw EmulatorInstallError("codesign exited with status \(result.terminationStatus)")
        }
    }
}

/// The run paths of a 64-bit Mach-O executable: `LC_RPATH` load commands,
/// each with a zero-padded string.
enum MachORunPath {
    private static let magic: UInt32 = 0xFEED_FACF
    private static let runPathCommand: UInt32 = 0x8000_001C
    private static let headerSize = 32
    private static let commandCountOffset = 16

    /// False, with nothing changed, when there is no such run path or no
    /// room for the new one.
    static func replace(_ old: String, with new: String, in program: inout Data) -> Bool {
        guard let room = strings(in: program).first(where: { text(in: program[$0]) == old }) else { return false }
        let bytes = Data(new.utf8)
        // The string ends with a zero.
        guard bytes.count < room.count else { return false }
        program.replaceSubrange(room, with: bytes + Data(count: room.count - bytes.count))
        return true
    }

    /// Where the run paths' strings are, padding included.
    private static func strings(in program: Data) -> [Range<Int>] {
        guard number(at: 0, in: program) == magic,
              let count = number(at: commandCountOffset, in: program) else { return [] }
        var found: [Range<Int>] = []
        var offset = headerSize
        for _ in 0 ..< count {
            guard let command = number(at: offset, in: program),
                  let size = number(at: offset + 4, in: program).map(Int.init),
                  size >= 8, offset + size <= program.count else { break }
            if command == runPathCommand, let start = number(at: offset + 8, in: program).map(Int.init),
               (12 ..< size).contains(start) {
                found.append(program.startIndex + offset + start ..< program.startIndex + offset + size)
            }
            offset += size
        }
        return found
    }

    private static func text(in bytes: Data) -> String? {
        String(data: bytes.prefix { $0 != 0 }, encoding: .utf8)
    }

    private static func number(at offset: Int, in program: Data) -> UInt32? {
        guard offset >= 0, offset + 4 <= program.count else { return nil }
        return program.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }
}
