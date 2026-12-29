import Foundation

/// Names for files that must not take another one's place.
enum FreeName {
    /// `name`, or "name 2", "name 3"… with its extension kept: the first
    /// one not `isTaken`.
    static func first(for name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let fileExtension = (name as NSString).pathExtension
        let stem = fileExtension.isEmpty ? name : (name as NSString).deletingPathExtension
        for number in 2... {
            let candidate = fileExtension.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(fileExtension)"
            if !isTaken(candidate) { return candidate }
        }
        return name
    }
}

/// Tells whether two files hold the same. Blocks on disk I/O.
struct FileComparison {
    private static let chunk = 4 << 20

    let files: FileDescribing & FilePartReading

    func isSame(_ a: URL, _ b: URL) throws -> Bool {
        let size = try files.describe(a).size
        guard try files.describe(b).size == size else { return false }
        var offset: Int64 = 0
        while offset < size {
            try Task.checkCancellation()
            let isEqual = try autoreleasepool {
                try files.readPart(of: a, at: UInt64(offset), count: Self.chunk)
                    == files.readPart(of: b, at: UInt64(offset), count: Self.chunk)
            }
            guard isEqual else { return false }
            offset += Int64(Self.chunk)
        }
        return true
    }
}
