import AppKit

let app = NSApplication.shared
// Unit tests are hosted in this app. Under XCTest the run loop still starts
// so the tests execute, but the real app never boots: that would load the
// user's config, talk to the guns and rewrite emulator settings.
let isHostingTests = TestHost.isHostingTests(environment: ProcessInfo.processInfo.environment)
// Top-level so it outlives `app.run()`: NSApplication holds its delegate weakly.
let delegate: NSApplicationDelegate = isHostingTests ? TestHostAppDelegate() : AppDelegate(assembler: AppAssemblerImpl(host: .live()))
app.delegate = delegate
if !isHostingTests {
    app.setActivationPolicy(.regular)
    app.appearance = NSAppearance(named: .darkAqua)
    app.activate(ignoringOtherApps: true)
}
app.run()
