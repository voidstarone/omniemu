import AppKit

/// Pictures of the consoles' controllers, and of a mouse for DOS.
@MainActor
protocol ConsoleIconLoading: AnyObject {
    /// Nil for a console there is no picture of.
    func icon(for consoleKey: String) async -> NSImage?
}

/// Reads the pictures Scripts/console-icons made of 3D models.
@MainActor
final class ConsoleIconLoaderImpl: ConsoleIconLoading {
    private let bundle: Bundle
    private let files: FileReading
    private var icons: [String: NSImage] = [:]

    init(bundle: Bundle, files: FileReading) {
        self.bundle = bundle
        self.files = files
    }

    func icon(for consoleKey: String) async -> NSImage? {
        if let icon = icons[consoleKey] { return icon }
        let data = await BackgroundDiskWork.value { [bundle, files] in
            bundle.url(forResource: "console_\(consoleKey)", withExtension: "png").flatMap { try? files.readData(from: $0) }
        }
        let icon = data.flatMap(NSImage.init(data:))
        icons[consoleKey] = icon
        return icon
    }
}
