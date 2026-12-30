import AppKit

/// Has the user pick BIOS files, or folders with some.
@MainActor
enum BIOSOpenPanel {
    static func choose(message: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Choose")
        panel.message = message
        return panel.runModal() == .OK ? panel.urls : []
    }
}
