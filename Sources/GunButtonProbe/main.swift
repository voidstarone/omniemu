import Foundation
import IOKit.hid
import GunCalibrationLib
import HIDAccess

// gun-buttons: interactive dev tool for identifying the buttons on a
// light gun. Opens every OmniEmu gun device (physical RetroShooter and
// RS3 Reaper guns, plus the OmniEmuGunHID virtual mouse / joystick pairs),
// prompts to press a button, and prints the HID identity the code sees:
// key names for keyboard usages, button numbers for button-page usages,
// hat directions. Aim axes are suppressed — this tool identifies
// buttons, not aim.
//
// Physical guns are opened even when the OmniEmuGunHID system extension
// claims them: the extension only replaces event dispatch, and raw HID
// clients still see the parsed element values (the same route the
// player-switch classifier uses).
//
// First run needs the Input Monitoring privacy permission for the
// terminal you run it from. If events never appear, check
// System Settings > Privacy & Security > Input Monitoring.

@MainActor
final class GunButtonProbe: @unchecked Sendable {
    // All state is MainActor-confined; @unchecked Sendable only lets
    // nonisolated closures hold the reference and hop back to the main
    // actor before touching anything.

    /// To every interface of the composite guns (mouse, keyboard, joystick)
    /// and the OmniEmuGunHID virtual devices, which have the same vendor.
    /// addDevice then filters to known gun PIDs so real keyboards and
    /// mice never join the probe.
    private let access: HIDDeviceAccessing
    private var devices: [HIDDevice] = []

    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.addDevice($0) }
        access.onDetach = { [weak self] in self?.removeDevice($0) }
    }

    private static let clock = Date.FormatStyle()
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)
        .second(.twoDigits)
        .secondFraction(.fractional(3))

    /// Starts matching; false (with a hint printed) when the HID manager
    /// cannot open, typically for lack of Input Monitoring permission.
    func start() -> Bool {
        if let error = access.start() {
            access.stop()
            print(String(format: "HID manager open failed (%#x). Grant this terminal Input Monitoring permission, then try again.", error.status))
            return false
        }
        return true
    }

    func stop() {
        guard access.isRunning else { return }
        access.stop()
        devices.forEach { $0.close() }
        devices.removeAll()
    }

    func listDevices() {
        if devices.isEmpty {
            print("No gun devices matched yet — plug the guns in.")
            return
        }
        print("Gun devices:")
        for (index, device) in devices.enumerated() {
            let pid = Int32(truncatingIfNeeded: device.info.productID)
            let model = GunModel.classify(pid: pid)
            print(String(format: "  [%d] %@  (PID 0x%04X, %@)", index + 1, deviceLabel(for: device), pid, model.displayName))
        }
    }

    // MARK: - Output reports

    /// Dumps every output element of every device: report id, usage, size
    /// and range. LED reports on the guns hide here.
    func listOutputElements() {
        for (index, device) in devices.enumerated() {
            print(String(format: "[%d] %@", index + 1, deviceLabel(for: device)))
            let outputs = device.elements.filter { $0.kind == .output }
            if outputs.isEmpty {
                print("    (no output elements)")
            }
            for element in outputs {
                let report = element.report ?? HIDElementDescription.Report(number: 0, bits: 0, count: 0)
                print(String(format: "    report %02d  page 0x%04X usage 0x%04X  bits %d x %d  min %d max %d",
                             report.number, element.usagePage, element.usage, report.bits, report.count,
                             element.logicalMin, element.logicalMax))
            }
        }
    }

    /// Writes an output report. The first byte must be the report id
    /// (use 0x00 for devices without report ids).
    func writeOutput(deviceIndex: Int, bytes: [UInt8]) {
        let device = devices[deviceIndex]
        let result = device.output.send(bytes, report: Int(bytes[0]))
        if result == kIOReturnSuccess {
            print("Wrote \(bytes.map { String(format: "%02X", $0) }.joined(separator: " ")) to [\(deviceIndex + 1)] \(deviceLabel(for: device))")
        } else {
            print(String(format: "Write to [%d] failed: %#x", deviceIndex + 1, result))
        }
    }

    /// Handles one stdin line. Runs on the main actor via the command
    /// hop in the readability handler.
    func handleCommand(_ line: String) {
        let parts = line.split(separator: " ").map(String.init)
        // An empty line splits into no parts; it means "list".
        switch (parts.first ?? "").lowercased() {
        case "q", "quit", "exit":
            stopAndExit()
        case "l", "list", "":
            listDevices()
        case "o", "outputs":
            listOutputElements()
        case "w", "write":
            guard parts.count >= 3, let index = Int(parts[1]), devices.indices.contains(index - 1) else {
                print("Usage: w <deviceIndex> <hex bytes...> — e.g. \"w 1 02 01\"")
                return
            }
            let bytes = parts.dropFirst(2).compactMap { UInt8($0, radix: 16) }
            guard bytes.count == parts.count - 2 else {
                print("Bad hex bytes: \(parts.dropFirst(2).joined(separator: " "))")
                return
            }
            writeOutput(deviceIndex: index - 1, bytes: bytes)
        default:
            print("Unknown command \"\(line)\" — l = list, o = output elements, w = write output report, q = quit.")
        }
    }

    /// Stops the probe and the run loop, ending the process. Idempotent:
    /// EOF and the q command can both fire during shutdown.
    func stopAndExit() {
        guard !isExiting else { return }
        isExiting = true
        FileHandle.standardInput.readabilityHandler = nil
        stop()
        print("Bye.")
        CFRunLoopStop(CFRunLoopGetMain())
    }

    private var isExiting = false

    // MARK: - Device attach/detach

    private func addDevice(_ device: HIDDevice) {
        let pid = Int32(truncatingIfNeeded: device.info.productID)
        guard !devices.contains(where: { $0 === device }), GunModel.classify(pid: pid) != .unknown else { return }

        let label = deviceLabel(for: device)
        do {
            try device.open { value in
                guard let decoded = Self.decode(
                    usagePage: value.element.usagePage, usage: value.element.usage, value: value.value
                ) else { return }
                print("[\(Date().formatted(Self.clock))] \(label): \(decoded)")
            }
        } catch {
            print("\(label): open failed")
            return
        }
        devices.append(device)
        print("Found: \(label)  (PID \(String(format: "0x%04X", pid)))")
    }

    private func removeDevice(_ device: HIDDevice) {
        guard let index = devices.firstIndex(where: { $0 === device }) else { return }
        devices.remove(at: index).close()
        print("Removed: \(deviceLabel(for: device))")
    }

    // MARK: - Decoding

    /// Decodes one input-value event into a human name, or nil when the
    /// event carries no button information (axis movement, releases).
    static func decode(usagePage: UInt32, usage: UInt32, value: Int) -> String? {
        // Keys, buttons and hat directions: the decoder shared with the
        // app's rebind capture, so both name the same presses.
        if let press = GunButtonInputDecoder.decodePress(usagePage: usagePage, usage: usage, value: value) {
            switch press {
            case .key(let usage):
                return "Key \(keyName(for: usage))"
            case .button(let number):
                return "Button \(number)"
            case .hat(let position):
                return hatName(for: position)
            }
        }
        // Everything else the probe still names. Releases double the log
        // without adding identification value.
        guard value != 0, usage != GunButtonInputDecoder.phantomUsage else { return nil }
        switch usagePage {
        case 0x01 where usage == 0x39:
            return nil // hat back in its neutral position
        case 0x01 where usage >= 0x90 && usage <= 0x93:
            return ["DPadUp", "DPadDown", "DPadRight", "DPadLeft"][Int(usage - 0x90)]
        case 0x01 where usage == 0x30 || usage == 0x31:
            return nil // aim axes; suppressed, this tool is for buttons
        case 0x01 where usage == 0x33 || usage == 0x34:
            return nil // spring-stick deflection axes; not buttons either
        default:
            return String(format: "page 0x%02X usage 0x%02X = %d", usagePage, usage, value)
        }
    }

    /// HID keyboard usage to key name, covering everything the guns send
    /// (letters, digits, arrows) plus the standard extras.
    private static func keyName(for usage: UInt32) -> String {
        if usage >= 0x04 && usage <= 0x1D {
            // Usage 0x04 = "a" ... 0x1D = "z".
            let scalar = UnicodeScalar(UInt8(usage - 0x04 + 0x41))
            return String(scalar)
        }
        switch usage {
        case 0x1E: return "1"
        case 0x1F: return "2"
        case 0x20: return "3"
        case 0x21: return "4"
        case 0x22: return "5"
        case 0x23: return "6"
        case 0x24: return "7"
        case 0x25: return "8"
        case 0x26: return "9"
        case 0x27: return "0"
        case 0x28: return "Enter"
        case 0x29: return "Esc"
        case 0x2A: return "Backspace"
        case 0x2B: return "Tab"
        case 0x2C: return "Space"
        case 0x2D: return "-"
        case 0x2E: return "="
        case 0x2F: return "["
        case 0x30: return "]"
        case 0x31: return "\\"
        case 0x33: return ";"
        case 0x34: return "'"
        case 0x35: return "`"
        case 0x36: return ","
        case 0x37: return "."
        case 0x38: return "/"
        case 0x39: return "CapsLock"
        case 0x3A...0x45: return "F\(usage - 0x39)"
        case 0x49: return "Insert"
        case 0x4A: return "Home"
        case 0x4B: return "PageUp"
        case 0x4C: return "Delete"
        case 0x4D: return "End"
        case 0x4E: return "PageDown"
        case 0x4F: return "→"
        case 0x50: return "←"
        case 0x51: return "↓"
        case 0x52: return "↑"
        case 0x53: return "NumLock"
        case 0xE0: return "Ctrl"
        case 0xE1: return "Shift"
        case 0xE2: return "Alt"
        case 0xE3: return "GUI"
        case 0xE4: return "Ctrl(R)"
        case 0xE5: return "Shift(R)"
        case 0xE6: return "AltGr"
        case 0xE7: return "GUI(R)"
        default: return String(format: "0x%02X", usage)
        }
    }

    /// Hat position (0...7) to direction; 0 = north, rotating clockwise.
    private static func hatName(for position: UInt32) -> String {
        let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        guard directions.indices.contains(Int(position)) else { return "Hat \(position)" }
        return "Hat \(directions[Int(position)])"
    }

    /// Stable per-interface label shown on each event line.
    private func deviceLabel(for device: HIDDevice) -> String {
        let pid = Int32(truncatingIfNeeded: device.info.productID)
        if let slot = GunModel.virtualSlot(pid: pid) {
            let kind = GunModel.classify(pid: pid) == .virtualGunMouse ? "mouse" : "stick"
            return "Gun \(slot) \(kind)"
        }
        let name = device.info.name ?? "gun"
        return "\(name) (\(Self.interfaceName(primaryUsage: device.info.primaryUsage ?? 0)))"
    }

    private static func interfaceName(primaryUsage: Int) -> String {
        switch primaryUsage {
        case 2: return "mouse"
        case 4: return "joystick"
        case 5: return "gamepad"
        case 6: return "keyboard"
        case 7: return "keypad"
        default: return "HID \(primaryUsage)"
        }
    }
}

// MARK: - Interactive loop

/// Splits arbitrary stdin chunks into newline-terminated lines. The
/// readability handler runs on an arbitrary queue, so the buffer is
/// lock-protected; the probe (and everything it touches) stays on the
/// main actor.
final class LineParser: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = ""

    func append(_ data: Data) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        buffer += String(decoding: data, as: UTF8.self)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: "\n") {
            lines.append(String(buffer[..<newline]).trimmingCharacters(in: .whitespaces))
            buffer.removeSubrange(...newline)
        }
        return lines
    }
}

// Without the permission macOS lists no devices and says nothing.
IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
let probe = GunButtonProbe(access: HIDDeviceAccessImpl(
    matching: [.vendor(0x0483)], on: CFRunLoopGetMain(), opensAll: true, delivery: .afterwards
))
guard probe.start() else {
    exit(1)
}
print("OmniEmu gun button probe — press each button to identify it.")
print("Commands: l = list devices, o = output elements, w = write output report, q = quit. Ctrl-C also quits.")
// Matching callbacks for already-attached devices arrive right after
// the manager opens; wait a beat so the first listing is complete.
Task { @MainActor in
    try? await Task.sleep(for: .milliseconds(500))
    probe.listDevices()
    print("Press a button on any listed gun — its HID identity prints below.")
}

let parser = LineParser()
FileHandle.standardInput.readabilityHandler = { handle in
    let data = handle.availableData
    if data.isEmpty {
        // EOF: stdin closed, nothing left to do.
        Task { @MainActor in probe.stopAndExit() }
        return
    }
    for line in parser.append(data) {
        Task { @MainActor in probe.handleCommand(line) }
    }
}

// Ctrl-C quits cleanly: DispatchSourceSignal handles the signal on a
// dedicated queue and hops to the main actor.
let signalSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
signalSource.setEventHandler {
    Task { @MainActor in probe.stopAndExit() }
}
signalSource.resume()
signal(SIGINT, SIG_IGN)

// The HID callbacks fire on the main run loop; stdin commands arrive on
// the main queue, which the run loop drains. Run until stopAndExit
// stops the loop.
CFRunLoopRun()
