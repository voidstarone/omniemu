import Foundation
import HIDAccess
import IOKit.hid

/// Reads the PS / Xbox button from raw HID. macOS withholds that button
/// from Game Controller clients that are not frontmost, and during a game
/// OmniEmu never is. Pads are opened shared, so the game keeps them.
@MainActor
final class HIDHomeButtonMonitorImpl: HomeButtonMonitor {
    var onPressed: (() -> Void)?

    private let access: HIDDeviceAccessing
    private var pads: [ObjectIdentifier: HIDHomeButtonPad] = [:]

    static let matches = [HIDDeviceMatch.usage(kHIDUsage_GD_GamePad)]

    /// - Parameter access: to `matches`.
    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.pads.removeValue(forKey: $0.id)?.close() }
    }

    func start() {
        guard !access.isRunning else { return }
        access.start()
    }

    func stop() {
        access.stop()
        pads.values.forEach { $0.close() }
        pads = [:]
    }

    private func attach(_ device: HIDDevice) {
        guard pads[device.id] == nil,
              let encoding = HomeButtonEncoding.of(vendorID: device.info.vendorID, productID: device.info.productID) else { return }
        let name = device.info.name ?? "?"
        let pad = HIDHomeButtonPad(device: device, encoding: encoding) { [weak self] in self?.onPressed?() }
        do {
            try pad.open()
            pads[device.id] = pad
            NSLog("OmniEmu overlay: watching the Home button of %@", name)
        } catch {
            NSLog("OmniEmu overlay: cannot read the Home button of %@ (%#x)", name, error.status)
        }
    }
}

/// One pad: turns its reports or element values into press edges.
@MainActor
private final class HIDHomeButtonPad {
    private let device: HIDDevice
    private let encoding: HomeButtonEncoding
    private let onPressed: () -> Void
    private var isPressed = false

    init(device: HIDDevice, encoding: HomeButtonEncoding, onPressed: @escaping () -> Void) {
        self.device = device
        self.encoding = encoding
        self.onPressed = onPressed
    }

    func open() throws(HIDOpenError) {
        guard encoding == .element else {
            return try device.openForReports { [weak self, encoding] report in
                if let isPressed = SonyHomeButtonReport.isPressed(in: report, encoding: encoding) { self?.update(isPressed) }
            }
        }
        try device.open { [weak self] value in
            guard HomeButtonElement.matches(usagePage: value.element.usagePage, usage: value.element.usage) else { return }
            self?.update(value.value != 0)
        }
    }

    func close() { device.close() }

    private func update(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        if pressed { onPressed() }
    }
}
