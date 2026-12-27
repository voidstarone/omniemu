import AppKit

/// Owns the player's window and turns every way of quitting (Escape, ⌘Q,
/// closing the window, a signal from Mamer) into one that saves first.
@MainActor
final class PlayerAppDelegate: NSObject, NSApplicationDelegate {
    private let player: GamePlayer
    private let title: String
    private let windowed: Bool
    private var window: NSWindow?
    private var quitSignals: [DispatchSourceSignal] = []

    init(player: GamePlayer, title: String, windowed: Bool) {
        self.player = player
        self.title = title
        self.windowed = windowed
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitSignals = [SIGTERM, SIGINT].map(quitOnSignal)
        NSApp.mainMenu = makeMenu()
        let window = makeWindow()
        self.window = window
        window.contentView = player.view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(player.view)
        NSApp.activate(ignoringOtherApps: true)
        player.onQuit = { NSApp.terminate(nil) }
        player.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        do {
            try player.stop()
        } catch {
            // NSApp.terminate always exits with 0, which would hide this.
            FileHandle.standardError.write(
                Data("MamerPlayer: cannot write the save: \(error.localizedDescription)\n".utf8)
            )
            exit(EXIT_FAILURE)
        }
    }

    private func quitOnSignal(_ number: Int32) -> DispatchSourceSignal {
        // The default action would end the process before the source fires.
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        source.resume()
        return source
    }

    private func makeWindow() -> NSWindow {
        if windowed {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.title = title
            window.center()
            return window
        }
        // A borderless window covers the screen at once, without the
        // full-screen Space animation.
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        let frame = (NSScreen.main ?? NSScreen.screens.first)?.frame ?? .zero
        let window = BorderlessWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.backgroundColor = .black
        return window
    }

    private func makeMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Game", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }
}

/// Borderless windows refuse keyboard focus by default.
private final class BorderlessWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
