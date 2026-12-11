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

    /// Vendor match catches every interface of the composite guns;
    /// addDevice keeps only the physical PIDs. A failed open abandons the
    /// monitor: the capture ends at once with no input. Lazy so the
    /// handlers can capture self after full initialization.
    private lazy var monitor = HIDDeviceMonitor(
        matching: [kIOHIDVendorIDKey: 0x0483],
        requestsListenAccess: true,
        openFailurePolicy: .abandon,
        onAttach: { [weak self] device in self?.addDevice(device) },
        onDetach: { [weak self] device in self?.removeDevice(device) }
    )
    private var sessions: [HIDDeviceSession<RebindCaptureSession>] = []
    private var captured = false
    private var timeoutTask: Task<Void, Never>?

    func start() {
        guard !monitor.isRunning else { return }
        captured = false
        let openResult = monitor.start()
        if openResult != kIOReturnSuccess {
            NSLog("Mamer rebind capture manager open failed (%#x)", openResult)
            finish(nil)
            return
        }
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
        monitor.stop()
        for session in sessions {
            session.close()
        }
        sessions.removeAll()
        onCapture?(input)
    }

    private func addDevice(_ device: IOHIDDevice) {
        guard !captured else { return }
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
    /// Pure, so nonisolated; internal (not private) so tests can reach it.
    nonisolated static func decode(usagePage: UInt32, usage: UInt32, value: Int) -> RawGunInput? {
        switch GunButtonInputDecoder.decodePress(usagePage: usagePage, usage: usage, value: value) {
        case .key(let usage):
            return RawGunInput(kind: .key, usage: usage)
        case .button(let number):
            return RawGunInput(kind: .button, usage: number)
        case .hat(let position):
            return RawGunInput(kind: .hat, usage: position)
        case nil:
            return nil
        }
    }
}
