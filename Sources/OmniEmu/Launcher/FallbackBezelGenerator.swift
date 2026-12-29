import AppKit

/// Ensures a generic cabinet bezel artwork pack exists inside the MAME
/// directory, for use via `-fallback_artwork omniemu-fallback`. MAME shows it
/// only when a game has no external artwork and no driver layout of its own;
/// game-specific artwork always takes precedence.
///
/// The pack is a 16:9 `default.lay` with a centered 4:3 screen hole over a
/// wood-grain cabinet frame. With `-artwork_crop` MAME fills the letterboxed
/// edges with the frame on any display orientation.
///
/// Generation is nonisolated so callers can render off the main thread.
enum FallbackBezelGenerator {
    /// Serializes generation when the cabinet's background load races the
    /// launcher's pre-spawn check.
    private static let ensureLock = NSLock()
    /// Artwork name passed to `-fallback_artwork`; matches the folder name.
    static let artworkName = "omniemu-fallback"

    /// Where the pack lives inside a MAME directory.
    static func artworkDirectory(mameDirectory: URL) -> URL {
        mameDirectory
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(artworkName, isDirectory: true)
    }

    /// The bezel image MAME (and OmniEmu's cabinet mode) render.
    static func bezelImageURL(mameDirectory: URL) -> URL {
        artworkDirectory(mameDirectory: mameDirectory).appendingPathComponent("bezel.png")
    }

    private static let imageSize = NSSize(width: 2560, height: 1440)
    private static let screenAspect: CGFloat = 4.0 / 3.0

    /// Creates `<mame dir>/artwork/omniemu-fallback/` (lay file plus bezel PNG)
    /// if it is not already there. Failures are logged, never thrown: the
    /// launch proceeds without a bezel rather than without a game. A failed
    /// render writes nothing, and an empty file left by an earlier failure
    /// counts as missing, so the pack is regenerated on the next call.
    static func ensure(
        mameDirectory: URL,
        fs: FileSystem,
        renderBezel: () -> Data? = FallbackBezelGenerator.renderBezelPNG
    ) {
        ensureLock.lock()
        defer { ensureLock.unlock() }

        let artworkDir = mameDirectory
            .appendingPathComponent("artwork", isDirectory: true)
            .appendingPathComponent(artworkName, isDirectory: true)
        let layURL = artworkDir.appendingPathComponent("default.lay")
        let pngURL = artworkDir.appendingPathComponent("bezel.png")

        guard !(hasContent(at: layURL, fs: fs) && hasContent(at: pngURL, fs: fs)) else { return }

        guard let png = renderBezel(), !png.isEmpty else {
            NSLog("OmniEmu: failed to render fallback bezel artwork; will retry on the next launch")
            return
        }
        do {
            try fs.createDirectory(at: artworkDir, withIntermediateDirectories: true)
            try fs.writeData(Data(layoutXML.utf8), to: layURL, options: .atomic)
            try fs.writeData(png, to: pngURL, options: .atomic)
            NSLog("OmniEmu: generated fallback bezel artwork at %@", artworkDir.path)
        } catch {
            NSLog("OmniEmu: failed to generate fallback bezel artwork: %@", error.localizedDescription)
        }
    }

    /// True when the file exists and is not empty. A zero-byte file is what
    /// a failed render used to leave behind; it must not pass for a pack.
    private static func hasContent(at url: URL, fs: FileSystem) -> Bool {
        guard fs.fileExists(atPath: url.path), let data = try? fs.readData(from: url) else { return false }
        return !data.isEmpty
    }

    /// Ensures the pack exists and loads its image. Safe to call off the main
    /// thread (cabinet entry renders the 2560x1440 PNG in the background).
    static func loadBezelImage(mameDirectory: URL, fs: FileSystem) -> NSImage? {
        ensure(mameDirectory: mameDirectory, fs: fs)
        return (try? fs.readData(from: bezelImageURL(mameDirectory: mameDirectory))).flatMap(NSImage.init(data:))
    }

    // MARK: - Layout

    /// 16:9 layout, screen hole centered at 4:3, bezel behind everything.
    private static var layoutXML: String {
        """
        <?xml version="1.0"?>
        <mamelayout version="2">
        \t<element name="bezel">
        \t\t<image file="bezel.png"/>
        \t</element>
        \t<view name="Cabinet">
        \t\t<element ref="bezel">
        \t\t\t<bounds left="0" top="0" right="16" bottom="9"/>
        \t\t</element>
        \t\t<screen index="0">
        \t\t\t<bounds left="2" top="0" right="14" bottom="9"/>
        \t\t</screen>
        \t</view>
        </mamelayout>
        """
    }

    // MARK: - Image

    /// The bezel as PNG data, or nil when the bitmap or its encoding could
    /// not be produced. Internal (not private) only so it can be `ensure`'s
    /// default renderer.
    static func renderBezelPNG() -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(imageSize.width),
            pixelsHigh: Int(imageSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }

        rep.size = imageSize

        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            return nil
        }
        NSGraphicsContext.current = context
        drawCabinet()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .png, properties: [:])
    }

    /// Wood cabinet frame with a black screen well in the center.
    private static func drawCabinet() {
        let frame = NSRect(origin: .zero, size: imageSize)

        // Wood surround.
        let wood = NSGradient(colors: [
            NSColor(calibratedRed: 0.22, green: 0.14, blue: 0.09, alpha: 1),
            NSColor(calibratedRed: 0.14, green: 0.09, blue: 0.055, alpha: 1),
            NSColor(calibratedRed: 0.10, green: 0.06, blue: 0.04, alpha: 1),
        ])!
        wood.draw(in: frame, angle: 0)

        // Subtle vertical grain.
        NSColor(calibratedWhite: 0, alpha: 0.10).setStroke()
        let grain = NSBezierPath()
        grain.lineWidth = 2
        var x: CGFloat = 0
        while x < frame.width {
            x += 46
            grain.move(to: NSPoint(x: x, y: 0))
            grain.line(to: NSPoint(x: x + 2, y: frame.height))
        }
        grain.stroke()

        // Screen well: black hole at 4:3, centered.
        let holeHeight = frame.height
        let holeWidth = holeHeight * screenAspect
        let hole = NSRect(
            x: (frame.width - holeWidth) / 2,
            y: 0,
            width: holeWidth,
            height: holeHeight
        )
        NSColor.black.setFill()
        hole.fill()

        // Dark rim around the well so the screen sits recessed.
        let rim = hole.insetBy(dx: -70, dy: -70)
        let rimGlow = NSGradient(colors: [
            NSColor(calibratedWhite: 0, alpha: 0.85),
            NSColor(calibratedWhite: 0, alpha: 0.0),
        ])!
        let rimPath = NSBezierPath(rect: rim)
        rimPath.append(NSBezierPath(rect: hole))
        rimPath.windingRule = .evenOdd
        rimGlow.draw(in: rimPath, angle: 0)

        // Inner edge highlight around the well.
        NSColor(calibratedWhite: 0.28, alpha: 0.35).setStroke()
        let edge = NSBezierPath(rect: hole.insetBy(dx: 1, dy: 1))
        edge.lineWidth = 3
        edge.stroke()

        // Vignette toward the outer corners.
        let vignette = NSGradient(colors: [
            NSColor(calibratedWhite: 0, alpha: 0.0),
            NSColor(calibratedWhite: 0, alpha: 0.35),
        ])!
        let vignettePath = NSBezierPath(rect: frame.insetBy(dx: -300, dy: -300))
        vignettePath.append(NSBezierPath(rect: frame.insetBy(dx: 180, dy: 60)))
        vignettePath.windingRule = .evenOdd
        vignette.draw(in: vignettePath, angle: 0)
    }
}
