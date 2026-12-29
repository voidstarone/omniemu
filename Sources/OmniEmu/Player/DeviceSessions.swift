import Foundation
import GunCalibrationLib
import IOKit.hid

/// Opens every device of one kind and passes on what each reports by itself.
@MainActor
final class DeviceSessions {
    var onAttach: ((IOHIDDevice) -> Void)?
    var onDetach: ((IOHIDDevice) -> Void)?
    var onValue: ((HIDValueSnapshot, IOHIDDevice) -> Void)?

    private let usage: Int
    private let permission: InputMonitoringPermission
    private var monitor: HIDDeviceMonitor?
    private var sessions: [IOHIDDevice: HIDDeviceSession<DeviceSessions>] = [:]

    /// - Parameter usage: on the generic desktop page. Devices that are such a
    ///   thing only besides count, as some send part of their input so.
    init(usage: Int, permission: InputMonitoringPermission) {
        self.usage = usage
        self.permission = permission
    }

    /// False when macOS does not let OmniEmu read them. It asks the user then,
    /// unless they answered before.
    func start() -> Bool {
        guard monitor == nil else { return true }
        guard permission.access == .granted else {
            permission.request()
            return false
        }
        let monitor = HIDDeviceMonitor(
            matching: [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: usage],
            onAttach: { [weak self] in self?.attach($0) },
            onDetach: { [weak self] in self?.detach($0) }
        )
        self.monitor = monitor
        monitor.start()
        return true
    }

    /// Must be called before the sessions are let go.
    func stop() {
        sessions.values.forEach { $0.close() }
        sessions = [:]
        monitor?.stop()
        monitor = nil
    }

    private func attach(_ device: IOHIDDevice) {
        guard sessions[device] == nil else { return }
        let session = HIDDeviceSession(device: device, owner: self) { owner, value in
            // Values may still arrive after `stop`.
            if owner.sessions[device] != nil { owner.onValue?(value, device) }
        }
        let result = session.open()
        guard result == kIOReturnSuccess else {
            NSLog("OmniEmu: cannot read an input device (0x%08x)", UInt32(bitPattern: result))
            return
        }
        sessions[device] = session
        onAttach?(device)
    }

    private func detach(_ device: IOHIDDevice) {
        guard let session = sessions.removeValue(forKey: device) else { return }
        session.close()
        onDetach?(device)
    }
}
