import Foundation
import GunCalibrationLib
import IOKit.hid

/// Reads the PS / Xbox button from raw HID. macOS withholds that button
/// from Game Controller clients that are not frontmost, and during a game
/// OmniEmu never is. Pads are opened shared, so the game keeps them.
@MainActor
final class HIDHomeButtonMonitorImpl: HomeButtonMonitor {
    var onPressed: (() -> Void)?

    private lazy var monitor = HIDDeviceMonitor(
        matching: [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_GamePad,
        ],
        onAttach: { [weak self] in self?.attach($0) },
        onDetach: { [weak self] in self?.detach($0) }
    )
    private var pads: [HIDHomeButtonPad] = []

    func start() {
        guard !monitor.isRunning else { return }
        monitor.start()
    }

    func stop() {
        monitor.stop()
        for pad in pads { pad.close() }
        pads = []
    }

    private func attach(_ device: IOHIDDevice) {
        guard !pads.contains(where: { $0.device === device }),
              let encoding = HomeButtonEncoding.of(
                  vendorID: IOHIDDeviceInfo.vendorID(of: device),
                  productID: Int(IOHIDDeviceInfo.productID(of: device))
              ) else { return }
        let name = IOHIDDeviceInfo.productName(of: device) ?? "?"
        let pad = HIDHomeButtonPad(device: device, encoding: encoding) { [weak self] in
            self?.onPressed?()
        }
        let result = pad.open()
        guard result == kIOReturnSuccess else {
            NSLog("OmniEmu overlay: cannot read the Home button of %@ (%#x)", name, result)
            return
        }
        pads.append(pad)
        NSLog("OmniEmu overlay: watching the Home button of %@", name)
    }

    private func detach(_ device: IOHIDDevice) {
        pads.first { $0.device === device }?.close()
        pads.removeAll { $0.device === device }
    }
}

/// One opened pad: turns its reports or element values into press edges.
/// The C callbacks hold an unretained pointer to it, so `close()` must run
/// before it is released.
@MainActor
private final class HIDHomeButtonPad {
    private static let reportCapacity = 512

    let device: IOHIDDevice
    private let encoding: HomeButtonEncoding
    private let onPressed: () -> Void
    private var isPressed = false
    private var elementSession: HIDDeviceSession<HIDHomeButtonPad>?
    /// Written by IOKit for as long as the report callback is registered.
    private var reportBuffer: UnsafeMutablePointer<UInt8>?

    init(device: IOHIDDevice, encoding: HomeButtonEncoding, onPressed: @escaping () -> Void) {
        self.device = device
        self.encoding = encoding
        self.onPressed = onPressed
    }

    func open() -> IOReturn {
        encoding == .element ? openElements() : openReports()
    }

    func close() {
        elementSession?.close()
        elementSession = nil
        guard let reportBuffer else { return }
        IOHIDDeviceRegisterInputReportCallback(device, reportBuffer, Self.reportCapacity, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        reportBuffer.deallocate()
        self.reportBuffer = nil
    }

    private func openElements() -> IOReturn {
        let session = HIDDeviceSession(device: device, owner: self) { pad, value in
            guard HomeButtonElement.matches(usagePage: value.usagePage, usage: value.usage) else { return }
            pad.update(isPressed: value.intValue != 0)
        }
        elementSession = session
        return session.open()
    }

    private func openReports() -> IOReturn {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else { return result }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.reportCapacity)
        reportBuffer = buffer
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.reportCapacity, { context, _, _, _, _, report, length in
            guard let context else { return }
            // Scheduled on the main run loop, so already on the main actor.
            // Decoded here: IOKit reuses the buffer for the next report.
            let pad = Unmanaged<HIDHomeButtonPad>.fromOpaque(context).takeUnretainedValue()
            nonisolated(unsafe) let bytes = UnsafeBufferPointer(start: report, count: length)
            MainActor.assumeIsolated { pad.receive(bytes) }
        }, Unmanaged.passUnretained(self).toOpaque())
        return result
    }

    private func receive(_ report: UnsafeBufferPointer<UInt8>) {
        guard let pressed = SonyHomeButtonReport.isPressed(in: report, encoding: encoding) else { return }
        update(isPressed: pressed)
    }

    private func update(isPressed pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        guard pressed else { return }
        // Hop first: the handler may stop the monitor, which frees the
        // buffer IOKit is still delivering from.
        Task { onPressed() }
    }
}
