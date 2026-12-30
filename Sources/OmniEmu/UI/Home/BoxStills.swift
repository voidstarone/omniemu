import AppKit
import SwiftUI

/// A cover in its packaging as it stands on a shelf.
struct BoxStillRequest {
    let cover: NSImage?
    let packaging: GamePackaging
    let title: String
    /// Points.
    let size: CGSize
    /// Of a cover without packaging.
    let cornerRadius: CGFloat
    /// Pixels per point.
    let scale: CGFloat
    let colorScheme: ColorScheme
}

/// A picture of a box with its shadow.
struct BoxStill {
    /// Room for the shadow around the box, in points.
    static let margin: CGFloat = 14

    let image: CGImage
    let scale: CGFloat
    /// Of the box in it, in points.
    let boxHeight: CGFloat
}

/// Makes pictures of boxes. Shelves show these: a box in layers is worth
/// its cost only on a game's page, where it turns.
@MainActor
protocol BoxStills: AnyObject {
    /// Nil when the task that asks was cancelled meanwhile.
    func still(for request: BoxStillRequest) async -> BoxStill?
}

@MainActor
final class BoxStillsImpl: BoxStills {
    private struct Key: Hashable {
        let cover: ObjectIdentifier?
        let packaging: GamePackaging
        let title: String
        let width: CGFloat
        let height: CGFloat
        let cornerRadius: CGFloat
        let scale: CGFloat
        let colorScheme: ColorScheme

        init(_ request: BoxStillRequest) {
            cover = request.cover.map(ObjectIdentifier.init)
            packaging = request.packaging
            title = request.title
            width = request.size.width
            height = request.size.height
            cornerRadius = request.cornerRadius
            scale = request.scale
            colorScheme = request.colorScheme
        }
    }

    private final class KeyBox: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? KeyBox)?.key == key }
    }

    private final class Entry {
        let still: BoxStill
        /// Its identifier may go to another image once it is gone.
        weak var cover: NSImage?

        init(still: BoxStill, cover: NSImage?) {
            self.still = still
            self.cover = cover
        }
    }

    private let cache = NSCache<KeyBox, Entry>()
    private let limiter: ArtworkLoadLimiter

    /// - Parameter cacheLimit: bytes of pictures to keep.
    init(cacheLimit: Int = 256 << 20, maxConcurrentCovers: Int = 4) {
        cache.totalCostLimit = cacheLimit
        limiter = ArtworkLoadLimiter(limit: max(1, maxConcurrentCovers))
    }

    func still(for request: BoxStillRequest) async -> BoxStill? {
        let key = KeyBox(Key(request))
        if let entry = cache.object(forKey: key), entry.cover === request.cover { return entry.still }

        await limiter.acquire()
        // Scrolled past while it waited.
        guard !Task.isCancelled else {
            await limiter.release()
            return nil
        }
        let cover = await Self.reduced(request.cover, to: request.size, scale: request.scale)
        let still = Task.isCancelled ? nil : Self.render(request, cover: cover)
        await limiter.release()
        if let still {
            cache.setObject(Entry(still: still, cover: request.cover), forKey: key, cost: still.image.bytesPerRow * still.image.height)
        }
        return still
    }

    /// Decodes the cover off the main thread, no larger than it is shown.
    private nonisolated static func reduced(_ cover: NSImage?, to size: CGSize, scale: CGFloat) async -> NSImage? {
        guard let cover else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> NSImage in
            guard let image = cover.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let space = CGColorSpace(name: CGColorSpace.sRGB) else { return cover }
            let ratio = min(max(size.width * scale / CGFloat(image.width), size.height * scale / CGFloat(image.height)), 1)
            let width = max(Int((CGFloat(image.width) * ratio).rounded(.up)), 1)
            let height = max(Int((CGFloat(image.height) * ratio).rounded(.up)), 1)
            guard let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return cover }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return context.makeImage().map { NSImage(cgImage: $0, size: cover.size) } ?? cover
        }.value
    }

    private static func render(_ request: BoxStillRequest, cover: NSImage?) -> BoxStill? {
        let renderer = ImageRenderer(
            content: PackagedCoverView(
                packaging: request.packaging, image: cover, title: request.title, cornerRadius: request.cornerRadius
            )
            .frame(width: request.size.width, height: request.size.height)
            .shadow(color: HomeColors.shelfShadow, radius: 5, y: 2)
            .padding(BoxStill.margin)
            .environment(\.colorScheme, request.colorScheme)
        )
        renderer.scale = request.scale
        return renderer.cgImage.map { BoxStill(image: $0, scale: request.scale, boxHeight: request.size.height) }
    }
}

extension BoxStillsImpl: MemoryCache {
    func emptyMemory() { cache.removeAllObjects() }
}

/// Takes the space of the box; its shadow falls outside. Plain, with a
/// spinner, until there is a picture.
struct BoxStillView: View {
    let still: BoxStill?
    let size: CGSize

    var body: some View {
        Group {
            if let still {
                Image(decorative: still.image, scale: still.scale)
                    // Until there is one of the new size.
                    .scaleEffect(still.boxHeight > 0 ? size.height / still.boxHeight : 1)
                    .padding(-BoxStill.margin)
            } else {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(HomeColors.stillPlaceholder)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}
