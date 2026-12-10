import Foundation
import IOKit.hid
import GunCalibrationLib

// gun-buttons: interactive dev tool for identifying the buttons on a
// light gun. Opens every Mamer gun device (physical RetroShooter and
// RS3 Reaper guns, plus the MamerGunHID virtual mouse / joystick pairs),
// prompts to press a button, and prints the HID identity the code sees:
// key names for keyboard usages, button numbers for button-page usages,
// hat directions. Aim axes are suppressed — this tool identifies
// buttons, not aim.
//
// Physical guns are opened even when the MamerGunHID system extension
// claims them: the extension only replaces event dispatch, and raw HID
// clients still see the parsed element values (the same route the
// player-switch classifier uses).
//
// First run needs the Input Monitoring privacy permission for the
// terminal you run it from. If events never appear, check
// System Settings > Privacy & Security > Input Monitoring.

@MainActor
final class GunButtonProbe: @unchecked Sendable {
    /// All state is MainActor-confined; @unchecked Sendable only lets
    /// nonisolated closures hold the reference and hop back to the main
    /// actor before touching anything.
    private var manager: IOHIDManager?
    private var sessions: [HIDDeviceSession<GunButtonProbe>] = []

    private static let clock = Date.FormatStyle()
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)
        .second(.twoDigits)
        .secondFraction(.fractional(3))

    func start() -> Bool {
        // HID device access is gated by the Input Monitoring privacy
        // setting; requesting here makes macOS show the prompt on first
        // run instead of failing silently.
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        // Match by vendor, not usage page: one vendor match catches
        // every interface of the composite guns (mouse, keyboard,
        // joystick) plus the MamerGunHID virtual devices, which reuse
        // vendor 0x0483. addDevice then filters to known gun PIDs so
        // real keyboards and mice never join the probe.
        let match: [String: Any] = [kIOHIDVendorIDKey: 0x0483]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let probe = Unmanaged<GunButtonProbe>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in probe.addDevice(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let probe = Unmanaged<GunButtonProbe>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in probe.removeDevice(device) }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if openResult != kIOReturnSuccess {
            print(String(format: "HID manager open failed (%#x). Grant this terminal Input Monitoring permission, then try again.", openResult))
            return false
        }
        manager = mgr
        return true
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
        for session in sessions {
            session.close()
        }
        sessions.removeAll()
    }

    func listDevices() {
        if sessions.isEmpty {
            print("No gun devices matched yet — plug the guns in.")
            return
        }
        print("Gun devices:")
        for (index, session) in sessions.enumerated() {
            let pid = IOHIDDeviceInfo.productID(of: session.device)
            let model = GunModel.classify(pid: pid)
            print(String(format: "  [%d] %@  (PID 0x%04X, %@)", index + 1, deviceLabel(for: session.device), pid, model.displayName))
        }
    }

    // MARK: - Output reports

    /// Dumps every output element of every device: report id, usage, size
    /// and range. LED reports on the guns hide here.
    func listOutputElements() {
        for (index, session) in sessions.enumerated() {
            print(String(format: "[%d] %@", index + 1, deviceLabel(for: session.device)))
            let elements = IOHIDDeviceCopyMatchingElements(session.device, nil, IOOptionBits(kIOHIDOptionsTypeNone))
                as? [IOHIDElement] ?? []
            let outputs = elements.filter { IOHIDElementGetType($0) == kIOHIDElementTypeOutput }
            if outputs.isEmpty {
                print("    (no output elements)")
            }
            for element in outputs {
                let size = IOHIDElementGetReportSize(element)
                let count = IOHIDElementGetReportCount(element)
                print(String(format: "    report %02d  page 0x%04X usage 0x%04X  bits %d x %d  min %d max %d",
                             IOHIDElementGetReportID(element),
                             IOHIDElementGetUsagePage(element),
                             IOHIDElementGetUsage(element),
                             size, count,
                             IOHIDElementGetLogicalMin(element),
                             IOHIDElementGetLogicalMax(element)))
            }
        }
    }

    /// Writes an output report. The first byte must be the report id
    /// (use 0x00 for devices without report ids).
    func writeOutput(deviceIndex: Int, bytes: [UInt8]) {
        let session = sessions[deviceIndex]
        let reportID = Int(bytes[0])
        let result = IOHIDDeviceSetReport(
            session.device,
            kIOHIDReportTypeOutput,
            reportID,
            bytes,
            bytes.count
        )
        if result == kIOReturnSuccess {
            print("Wrote \(bytes.map { String(format: "%02X", $0) }.joined(separator: " ")) to [\(deviceIndex + 1)] \(deviceLabel(for: session.device))")
        } else {
            print(String(format: "Write to [%d] failed: %#x", deviceIndex + 1, result))
        }
    }

    /// Handles one stdin line. Runs on the main actor via the command
    /// hop in the readability handler.
    func handleCommand(_ line: String) {
        let parts = line.split(separator: " ").map(String.init)
        switch parts[0].lowercased() {
        case "q", "quit", "exit":
            stopAndExit()
        case "l", "list", "":
            listDevices()
        case "o", "outputs":
            listOutputElements()
        case "w", "write":
            guard parts.count >= 3, let index = Int(parts[1]), sessions.indices.contains(index - 1) else {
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

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil else { return }
        guard !sessions.contains(where: { $0.device === device }) else { return }
        let pid = IOHIDDeviceInfo.productID(of: device)
        guard GunModel.classify(pid: pid) != .unknown else { return }

        let label = deviceLabel(for: device)
        let session = HIDDeviceSession(device: device, owner: self) { [weak self] probe, snapshot in
            guard let decoded = Self.decode(
                usagePage: snapshot.usagePage,
                usage: snapshot.usage,
                value: snapshot.intValue
            ) else { return }
            let time = Date().formatted(Self.clock)
            print("[\(time)] \(label): \(decoded)")
        }
        guard session.open() == kIOReturnSuccess else {
            print("\(label): open failed")
            return
        }
        sessions.append(session)
        print("Found: \(label)  (PID \(String(format: "0x%04X", pid)))")
    }

    private func removeDevice(_ device: IOHIDDevice) {
        guard let index = sessions.firstIndex(where: { $0.device === device }) else { return }
        let label = deviceLabel(for: sessions[index].device)
        sessions.remove(at: index).close()
        print("Removed: \(label)")
    }

    // MARK: - Decoding

    /// Decodes one input-value event into a human name, or nil when the
    /// event carries no button information (axis movement, releases).
    static func decode(usagePage: UInt32, usage: UInt32, value: Int) -> String? {
        // Releases double the log without adding identification value.
        guard value != 0 else { return nil }
        // The guns carry a phantom element whose usage reads 0xFFFFFFFF;
        // it fires around every key press and names nothing.
        guard usage != 0xFFFFFFFF else { return nil }
        switch usagePage {
        case 0x07:
            return "Key \(keyName(for: usage))"
        case 0x09:
            return "Button \(usage)"
        case 0x01 where usage == 0x39:
            return hatName(for: value)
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

    /// Hat-switch value to direction; value 0 = north, rotating clockwise.
    private static func hatName(for value: Int) -> String? {
        let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        guard value >= 0, value < directions.count else {
            return value == 15 ? nil : "Hat \(value)"
        }
        return "Hat \(directions[value])"
    }

    /// Stable per-interface label shown on each event line.
    private func deviceLabel(for device: IOHIDDevice) -> String {
        let pid = IOHIDDeviceInfo.productID(of: device)
        if let slot = GunModel.virtualSlot(pid: pid) {
            let kind = GunModel.classify(pid: pid) == .virtualGunMouse ? "mouse" : "stick"
            return "Gun \(slot) \(kind)"
        }
        let name = IOHIDDeviceInfo.productName(of: device) ?? "gun"
        return "\(name) (\(Self.interfaceName(primaryUsage: IOHIDDeviceInfo.primaryUsage(of: device))))"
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

let probe = GunButtonProbe()
guard probe.start() else {
    exit(1)
}
print("Mamer gun button probe — press each button to identify it.")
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
