import CoreGraphics
import FileAccess
import Foundation
import ImageIO
import PlayerControl

/// Reads the pictures kept with save states.
@MainActor
protocol StatePictureLoading: AnyObject {
    /// Nil for a state without one.
    func picture(of save: GameSave) async -> CGImage?
}

@MainActor
final class StatePictureLoaderImpl: StatePictureLoading {
    private let files: FileSystem

    init(files: FileSystem) { self.files = files }

    func picture(of save: GameSave) async -> CGImage? {
        guard let file = save.picture else { return nil }
        return await BackgroundDiskWork.value { [files] in
            guard let data = try? files.readData(from: file),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            // Decoded here, not when it is first drawn.
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }
}
