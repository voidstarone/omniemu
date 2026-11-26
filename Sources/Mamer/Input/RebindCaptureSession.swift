import Foundation
import IOKit.hid
import GunCalibrationLib

/// Short-lived capture session for the Controllers tab rebind flow:
/// opens the physical guns (not the virtual pair, which would echo the
/// same press) and reports the first button/key/hat input as a
/// `RawGunInput`, then stops listening.
@MainActor
final class RebindCaptureSession {
    /// Delivered once per `start()`; nil on timeout.
    var onCapture: ((RawGunInput?) -> Void)?

    private var manager: IOHIDManager?
    private var sessions: [HIDDeviceSession<RebindCaptureSession>] = []
    private var captured = false
    private var timeoutTask: Task<Void, Never>?

    func start() {
        guard manager == nil else { return }
        captured = false
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Vendor match catches every interface of the composite guns;
        // addDevice keeps only the physical PIDs.
        IOHIDManagerSetDeviceMatching(mgr, [kIOHIDVendorIDKey: 0x0483] as CFDictionary)

        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let session = Unmanaged<RebindCaptureSession>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in session.addDevice(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, { ctx, _, _, device in
            guard let ctx else { return }
            let session = Unmanaged<RebindCaptureSession>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in session.removeDevice(device) }
        }, context)

        IOHIDManagerScheduleWithRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        if openResult != kIOReturnSuccess {
            NSLog("Mamer rebind capture manager open failed (%#x)", openResult)
            finish(nil)
            return
        }
        manager = mgr
        // Give up after 20 s so the UI cannot sit in capture mode forever.
        timeoutTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            finish(nil)
        }
    }

    func stop() {
        finish(nil)
    }

    private func finish(_ input: RawGunInput?) {
        guard !captured else { return }
        captured = true
        timeoutTask?.cancel()
        timeoutTask = nil
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        self.manager = nil
        for session in sessions {
            session.close()
        }
        sessions.removeAll()
        onCapture?(input)
    }

    private func addDevice(_ device: IOHIDDevice) {
        guard manager != nil, !captured else { return }
        guard !sessions.contains(where: { $0.device === device }) else { return }
        let pid = IOHIDDeviceInfo.productID(of: device)
        // Physical guns only: the virtual mouse/stick echo the same
        // press and would race the real device for the capture.
        guard GunModel.seizedPIDs.contains(pid) else { return }

        let session = HIDDeviceSession(device: device, owner: self) { [weak self] probe, snapshot in
            guard let self, !self.captured else { return }
            guard let input = Self.decode(usagePage: snapshot.usagePage, usage: snapshot.usage, value: snapshot.intValue) else {
                return
            }
            self.finish(input)
        }
        guard session.open() == kIOReturnSuccess else { return }
        sessions.append(session)
    }

    private func removeDevice(_ device: IOHIDDevice) {
        guard let index = sessions.firstIndex(where: { $0.device === device }) else { return }
        sessions.remove(at: index).close()
    }

    /// Decodes one input-value event into a RawGunInput, or nil for
    /// releases, phantom elements and aim axes.
    private static func decode(usagePage: UInt32, usage: UInt32, value: Int) -> RawGunInput? {
        guard value != 0, usage != 0xFFFFFFFF else { return nil }
        switch usagePage {
        case 0x07:
            return RawGunInput(kind: .key, usage: usage)
        case 0x09:
            return RawGunInput(kind: .button, usage: usage)
        case 0x01 where usage == 0x39:
            guard value >= 0, value <= 7 else { return nil }
            return RawGunInput(kind: .hat, usage: UInt32(value))
        default:
            return nil
        }
    }
}
