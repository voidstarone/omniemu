import XCTest
import PlayerControl
@testable import OmniEmu

/// Setting controls for games the built-in player runs.
@MainActor
final class BuiltInControlsTests: XCTestCase {
    private struct FakeFinder: PadFinder {
        var pads: [ConnectedPad]
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] { pads }
    }

    private struct UnaskedFinder: PadFinder {
        func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
            XCTFail("nobody chose a pad")
            return []
        }
    }

    private struct NoWatcher: JoystickWatcher {
        func readings(seenBy emulator: PadEmulator, executable: String) -> AsyncStream<[JoystickReading]> {
            AsyncStream { $0.finish() }
        }
    }

    private final class SilentPads: PadPressMonitor {
        var onChange: ((PadState) -> Void)?
        func start() {}
        func stop() {}
    }

    private final class ScriptedMouse: MouseCapture {
        var onEnd: ((MouseInput?) -> Void)?
        private(set) var isListening = false
        func start(in window: NSWindow?) {}
        func listen(in window: NSWindow?) { isListening = true }
        func stop() { isListening = false }

        func move(_ axis: MouseAxis, _ half: PadAxis.Half) {
            guard isListening else { return }
            isListening = false
            onEnd?(.motion(axis, half))
        }
    }

    private let playStation = PadLayoutScope.console(key: "psx")
    private let store = PadLayoutStore(
        paths: AppPaths(supportDirectory: URL(fileURLWithPath: "/s"), cacheDirectory: URL(fileURLWithPath: "/c")), fs: FakeFS()
    )

    private func presenter(_ emulators: [String], showing console: String = "psx", mouse: MouseCapture? = nil) throws -> PadLayoutPresenter {
        let name = "BuiltInControlsTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defaults.set(console, forKey: "controls.lastConsole")
        return PadLayoutPresenter(
            store: store, finder: FakeFinder(pads: [.keyboard]), watcher: NoWatcher(), tvPads: TVLentPadsImpl(sleep: { _ in }),
            executables: Dictionary(uniqueKeysWithValues: emulators.map { ($0, "/\($0)") }), consoleNames: .standard,
            emulatorSelection: ConsoleEmulatorSelection(
                picks: [:], emulators: emulators.map { EmulatorConfig(id: $0, displayName: $0, executable: "/\($0)") }
            ),
            paneServices: .fake(monitor: SilentPads(), mouse: mouse ?? NoMouse(), defaults: defaults)
        )
    }

    private func press(_ code: Int, in pane: ControlsPaneController) {
        XCTAssertTrue(pane.keyChanged(KeyInput(code: code), flags: [], isDown: true))
        _ = pane.keyChanged(KeyInput(code: code), flags: [], isDown: false)
    }

    /// The touch screen and the microphone, too, on the 3D model and in the list.
    func testEverythingOnANintendoDSIsSetOnTheModel() throws {
        let scope = PadLayoutScope.console(key: "nds")
        let inputs = ConsoleInputCatalog.inputs(forConsoleKey: "nds"), ids = inputs.map(\.id)
        XCTAssertEqual(Set(ids).subtracting(["button_a", "button_b", "button_x", "button_y", "button_select", "button_start"]), [
            "dpad_up", "dpad_down", "dpad_left", "dpad_right", "shoulder_left", "shoulder_right",
            "stylus.up", "stylus.down", "stylus.left", "stylus.right", "stylus.press", "microphone",
        ])
        let core = try XCTUnwrap(LibretroCorePads.all.first { $0.fileName == "melondsds" }?.consoles["nds"])
        for id in ids { XCTAssertNotNil(core.targets[id], id) }
        for kind in [PadKind.gamepad(.standard), .keyboard] {
            let defaults = ConsoleInputCatalog.defaultBindings(forConsoleKey: "nds", kind: kind)
            for id in ids { XCTAssertFalse(defaults[id, default: []].isEmpty, "\(id) starts out with nothing") }
        }

        let descriptor = try XCTUnwrap(ConsoleControllerCatalog.controller(forConsoleKey: "nds"))
        let model = ControllerModelView(descriptor: descriptor, bundle: .omniEmu)
        model.animatesTurns = false
        model.translatesAutoresizingMaskIntoConstraints = true
        model.frame = NSRect(x: 0, y: 0, width: 600, height: 450)
        for input in inputs {
            model.selectedControlID = input.controlID
            let point = try XCTUnwrap(model.point(forInputID: input.id), input.id)
            XCTAssertEqual(model.inputID(at: point, among: ids), input.id)
        }

        let pane = try XCTUnwrap(presenter([BackendID.libretro], showing: "nds").makeControlsPane())
        store.setCaptureChoice(.nothing, for: .microphone)
        _ = pane.view
        pane.continueCheckbox.performClick(nil)
        pane.toggle(inputs[0])
        // One after the other, in the list's order.
        var order: [String] = []
        for code in ids.indices {
            order.append(try XCTUnwrap(pane.selectedInput?.id))
            press(code, in: pane)
        }
        XCTAssertEqual(Set(order), Set(ids))
        let keys = store.bindings(for: scope, player: 1, kind: .keyboard)
        for (code, id) in order.enumerated() { XCTAssertEqual(keys[id], [.key(KeyInput(code: code))], id) }
    }

    /// The microphone is chosen among the Mac's own; a button blows only
    /// without one.
    func testTheMicrophoneIsChosenFromAMenu() throws {
        let desk = ConnectedCaptureDevice(id: "usb:1", name: "Desk"), mac = ConnectedCaptureDevice(id: "mac", name: "MacBook Pro Microphone")
        let pane = try XCTUnwrap(presenter([BackendID.libretro], showing: "nds").makeControlsPane())
        _ = pane.view
        func titles() -> [String] { pane.captureMenu.popup.itemArray.filter { !$0.isSeparatorItem }.map(\.title) }
        func choose(_ title: String) {
            pane.captureMenu.popup.selectItem(withTitle: title)
            pane.captureMenu.popup.sendAction(pane.captureMenu.popup.action, to: pane.captureMenu.popup.target)
        }
        func hasBlow() -> Bool { pane.editor?.inputs.contains { $0.id == "microphone" } == true }
        pane.show(captureDevices: [mac, desk], isRefused: false)
        XCTAssertEqual(titles(), ["System Default", "MacBook Pro Microphone", "Desk", "None (Blow with a Button)"])
        XCTAssertEqual(pane.captureMenu.popup.titleOfSelectedItem, "System Default")
        XCTAssertFalse(hasBlow())

        choose("Desk")
        XCTAssertEqual(store.captureChoice(.microphone), .device(desk))
        pane.show(captureDevices: [mac], isRefused: true)
        XCTAssertEqual(pane.captureMenu.popup.titleOfSelectedItem, "Desk (not connected)")
        XCTAssertEqual(titles().last, "Allow in System Settings…")
        choose("Allow in System Settings…")
        XCTAssertEqual(store.captureChoice(.microphone), .device(desk), "not a choice")

        choose("None (Blow with a Button)")
        XCTAssertEqual(store.captureChoice(.microphone), .nothing)
        XCTAssertTrue(hasBlow())
        choose("System Default")
        XCTAssertEqual(store.captureChoice(.microphone), .automatic)

        let other = try XCTUnwrap(presenter([BackendID.libretro], showing: "snes").makeControlsPane())
        _ = other.view
        XCTAssertNil(other.captureMenu.popup.superview)
    }

    func testTheCameraIsChosenFromAMenu() throws {
        let webcam = ConnectedCaptureDevice(id: "usb:2", name: "Webcam")
        let pane = try XCTUnwrap(presenter([BackendID.libretro], showing: "ps2").makeControlsPane())
        _ = pane.view
        let popup = pane.captureMenu.popup, count = pane.editor?.inputs.count
        pane.show(captureDevices: [webcam], isRefused: false)
        XCTAssertNotNil(popup.superview)
        XCTAssertEqual(popup.itemArray.filter { !$0.isSeparatorItem }.map(\.title), ["Automatic", "Webcam", "None"])
        for (title, choice) in [("Webcam", CaptureChoice.device(webcam)), ("None", .nothing), ("Automatic", .automatic)] {
            popup.selectItem(withTitle: title)
            popup.sendAction(popup.action, to: popup.target)
            XCTAssertEqual(store.captureChoice(.camera), choice)
            XCTAssertEqual(popup.titleOfSelectedItem, title)
            XCTAssertEqual(pane.editor?.inputs.count, count, "no button stands in for it")
        }
        XCTAssertEqual(store.captureChoice(.microphone), .automatic)
    }

    /// A Mac with nothing but OmniEmu: once only the light guns were offered.
    func testPlayStationKeysAreSetOnTheKeyboard() throws {
        let pane = try XCTUnwrap(presenter([BackendID.libretro]).makeControlsPane())
        _ = pane.view
        let editor = try XCTUnwrap(pane.editor, "the keyboard is there without choosing it")
        let cross = try XCTUnwrap(editor.inputs.first { $0.id == "button_cross" })
        XCTAssertEqual(editor.controls(for: cross), [.key(KeyInput(code: 6))])

        pane.continueCheckbox.performClick(nil)
        pane.select(cross)
        press(49, in: pane)
        XCTAssertEqual(store.bindings(for: playStation, player: 1, kind: .keyboard)["button_cross"], [.key(KeyInput(code: 49))])
        XCTAssertEqual(pane.selectedInput?.id, "button_circle", "moves on")
        XCTAssertFalse(pane.keyChanged(KeyInput(code: 48), flags: [], isDown: true), "Tab is the player's")

        let game = TestPads.game(emulator: BackendID.libretro, console: "psx")
        let players = PadLaunchLayoutsImpl(store: store, finder: UnaskedFinder())
            .players(for: game, emulator: TestPads.builtInPlayStation, executable: "")
        let arguments = LibretroPadLayouts.arguments(for: players)
        let layout = try XCTUnwrap(arguments.last.flatMap { PlayerInputLayout($0) })
        XCTAssertEqual(layout.device, .keyboard)
        XCTAssertEqual(layout.sources[0], [49])
        XCTAssertEqual(layout.sources[8], [7])
    }

    func testMovingTheMouseSetsAChosenStickAtOnce() throws {
        let mouse = ScriptedMouse()
        let pane = try XCTUnwrap(presenter([BackendID.libretro], mouse: mouse).makeControlsPane())
        _ = pane.view
        func input(_ id: String) throws -> ConsoleInput { try XCTUnwrap(pane.editor?.inputs.first { $0.id == id }) }
        func bindings() -> PadBindings { store.bindings(for: playStation, player: 1, kind: .keyboard) }

        pane.continueCheckbox.performClick(nil)
        pane.select(try input("stick_right.up"))
        mouse.move(.y, .negative)
        XCTAssertEqual(bindings()["stick_right.up"], [.mouse(.motion(.y, .negative))])
        XCTAssertEqual(bindings()["stick_right.down"], [.mouse(.motion(.y, .positive))])
        XCTAssertEqual(pane.selectedInput?.id, "stick_right.left")
        mouse.move(.x, .negative)
        XCTAssertEqual(bindings()["stick_right.right"], [.mouse(.motion(.x, .positive))])
        XCTAssertFalse(mouse.isListening, "the stick is done")

        pane.select(try input("button_cross"))
        XCTAssertFalse(mouse.isListening, "the pointer is on its way somewhere")
        pane.select(try input("stick_left.up"))
        XCTAssertTrue(mouse.isListening)
        press(13, in: pane)
        XCTAssertEqual(bindings()["stick_left.up"], [.key(KeyInput(code: 13))])
        XCTAssertFalse(mouse.isListening, "whoever sets keys goes on with keys")
        pane.select(nil)
        XCTAssertFalse(mouse.isListening)
    }

    func testGunsAreOfferedOnlyAlongWithLightGuns() throws {
        let presenter = try presenter([BackendID.libretro])
        let game = TestPads.game(emulator: BackendID.libretro, console: "psx")
        XCTAssertTrue(presenter.canEdit(game), "it has pads as well")
        func offersGun() throws -> Bool {
            let pane = try XCTUnwrap(presenter.makeControlsPane())
            func popups(in view: NSView) -> [NSPopUpButton] {
                (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popups)
            }
            return popups(in: pane.view).flatMap(\.itemTitles).contains { $0.contains("GunCon") }
        }
        XCTAssertFalse(try offersGun())
        presenter.offersLightGuns = true
        XCTAssertTrue(try offersGun())
    }

    func testThePlayerWithAPadCanTakeTheKeyboard() throws {
        store.setPad(TestPads.dualSense.reference, forPlayer: 1)
        let pane = try XCTUnwrap(presenter([BackendID.libretro]).makeControlsPane())
        _ = pane.view
        pane.show(connected: [TestPads.dualSense.reference, .keyboard])
        pane.select(pane.editor?.inputs.first { $0.id == "button_cross" })
        press(49, in: pane)
        XCTAssertEqual(pane.player, 1)
        XCTAssertEqual(store.pad(forPlayer: 1, playing: "psx"), .keyboard)
        XCTAssertEqual(store.pad(forPlayer: 1), TestPads.dualSense.reference, "still theirs for other consoles")
        XCTAssertEqual(
            store.pad(forPlayer: 1, playing: "psx", emulator: .duckStation), TestPads.dualSense.reference,
            "DuckStation takes no keyboard"
        )
    }

    /// Editing DuckStation's controls does nothing for games it does not run.
    func testControlsAreThoseOfTheEmulatorThatRunsTheConsole() throws {
        let pane = try XCTUnwrap(presenter([BackendID.duckStation, BackendID.libretro]).makeControlsPane())
        _ = pane.view
        XCTAssertEqual(pane.editor?.controls(for: try XCTUnwrap(pane.editor?.inputs.first { $0.id == "button_cross" })).first?.rawValue, "key6")
        let alone = try XCTUnwrap(presenter([BackendID.duckStation]).makeControlsPane())
        _ = alone.view
        XCTAssertNil(alone.editor, "no keyboard there")
    }

    func testAPadsLayoutReachesThePlayer() throws {
        let pad = TestPads.player(2, TestPads.dualSense, console: "psx", changes: ["button_cross": [.east], "button_circle": [.south]])
        let layout = try XCTUnwrap(LibretroPadLayouts.arguments(for: [pad]).last.flatMap { PlayerInputLayout($0) })
        XCTAssertEqual(layout.player, 2)
        XCTAssertEqual(layout.device, .gamepad(kind: "dualSense"))
        XCTAssertEqual(layout.sources[0], [8])
        XCTAssertEqual(layout.sources[8], [0])
        XCTAssertEqual(layout.sources[19], [19])
    }

    func testEveryConsoleOfTheBuiltInPlayerCanBeBoundToKeys() {
        for key in (LibretroSystem.standard + LibretroSystem.onDemand).map(\.console.key) {
            guard let emulator = PadEmulator.emulator(id: BackendID.libretro, consoleKey: key) else { XCTFail(key); continue }
            let controllers = emulator.takesOtherControllers ? ConsoleControllerCatalog.controllerKeys(forConsoleKey: key) : [key]
            for controller in controllers {
                let all = Set(ConsoleInputCatalog.inputs(forConsoleKey: controller).map(\.id))
                let missing = all.subtracting(emulator.inputs(ofController: controller).map(\.id))
                XCTAssertTrue(missing.allSatisfy { isBeyondTheCore($0, of: controller) }, "\(controller) \(missing)")
                XCTAssertTrue(Set(LibretroPadLayouts.targets(forControllerKey: controller).keys).isSubset(of: all.union(knownExtras)), controller)
            }
        }
    }

    private func isBeyondTheCore(_ input: String, of controller: String) -> Bool {
        switch controller {
        // Dolphin's has no control left for it beside a Nunchuk.
        case "wii": return input.hasPrefix("tilt.")
        // MAME's knows eight buttons and two pedals.
        case ConsoleControllerCatalog.arcadeWheelKey, ConsoleControllerCatalog.arcadeClutchWheelKey:
            return ["button_9", "button_10", "pedal_clutch"].contains(input)
        // Knobs turn one way only.
        case ConsoleControllerCatalog.arcadeSpinnerKey: return ["spinner.up", "spinner.down"].contains(input)
        default: return false
        }
    }

    /// Inputs of a console's other controllers, which share its map.
    private let knownExtras: Set<String> = [
        "button_x", "button_y", "button_z", "button_mode", "paddle.left", "paddle.right", "driving.left", "driving.right", "button_paddle",
    ]

    func testUnchangedKeysWorkEveryButton() {
        for emulator in PadEmulator.all where emulator.id == BackendID.libretro && emulator.readsKeyboard {
            for key in emulator.consoleKeys {
                let keys = ConsoleInputCatalog.defaultBindings(forConsoleKey: key, kind: .keyboard)
                for input in emulator.inputs(ofController: key) where !input.id.hasPrefix("swing.") {
                    // The 5200's right fire buttons double the left ones.
                    if key == "a5200", input.id.hasPrefix("button_fire"), input.id.hasSuffix("right") { continue }
                    XCTAssertNotEqual(keys[input.id] ?? [], [], "\(key) \(input.id)")
                }
            }
        }
    }

    private func layout(_ controller: String, _ changes: PadBindings) throws -> PlayerInputLayout {
        let bindings = ConsoleInputCatalog.defaultBindings(forConsoleKey: controller, kind: .keyboard).merging(changes) { $1 }
        let player = PlayerPad(player: 1, controllerKey: controller, pad: .keyboard, index: 0, nameOrdinal: 1, bindings: bindings)
        return try XCTUnwrap(LibretroPadLayouts.arguments(for: [player]).last.flatMap { PlayerInputLayout($0) })
    }

    func testTheMouseIsBoundBesideTheKeys() throws {
        let sticks = try layout("ps2", [
            "stick_right.left": [.mouse(.motion(.x, .negative))], "stick_right.right": [.mouse(.motion(.x, .positive))],
            "trigger_right": [.mouse(.button(0))],
        ])
        XCTAssertEqual(sticks.sources[21], [MouseSource.left.number])
        XCTAssertEqual(sticks.sources[20], [MouseSource.right.number])
        XCTAssertEqual(sticks.sources[13], [MouseSource.button(0).number])
        XCTAssertEqual(sticks.sources[0], [6], "keys stay")
        XCTAssertTrue(sticks.usesMouseMotion)
    }

    func testMouseButtonsAreTakenForTheKeyboardsPlayer() throws {
        let mouse = ScriptedMouse()
        let pane = try XCTUnwrap(presenter([BackendID.libretro], mouse: mouse).makeControlsPane())
        _ = pane.view
        pane.select(pane.editor?.inputs.first { $0.id == "button_cross" })
        mouse.onEnd?(.button(0))
        XCTAssertEqual(store.bindings(for: playStation, player: 1, kind: .keyboard)["button_cross"], [.mouse(.button(0))])
        XCTAssertEqual(PadKind.keyboard.label(for: .mouse(.button(0))), String(localized: "Left click", bundle: .omniEmu))
    }

    /// The core swings with the right stick while L3 is held.
    func testASwingOfTheWiiRemoteTakesTwoControls() throws {
        let wii = try layout("wii", ["swing.up": [.key(KeyInput(code: 17))]])
        XCTAssertEqual(wii.sources[14], [17])
        XCTAssertEqual(wii.sources[23], [34, 17], "with the pointer's own key")
        XCTAssertEqual(LibretroSystem.system(forConsoleKey: "wii")?.options["dolphin_swing_modifier"], "L3")
    }

    func testKeysAreSavedByPlace() {
        XCTAssertEqual(PadInput(rawValue: "key49"), .key(KeyInput(code: 49)))
        XCTAssertEqual(PadInput.key(KeyInput(code: 49)).rawValue, "key49")
        XCTAssertNil(KeyInput(rawValue: "key"))
        XCTAssertEqual(KeyNamingImpl().name(of: KeyInput(code: 126)), "↑")
        XCTAssertFalse(KeyNamingImpl().name(of: KeyInput(code: 6)).isEmpty)
    }
}
