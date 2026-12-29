import Foundation
import Darwin
import FileAccess
import IOKit
import GunWatchdogLib

// Gun watchdog daemon, registered by the OmniEmu app via SMAppService
// (LaunchDaemons plist com.tlee.OmniEmu.gunwatchdog.plist). Supervises the
// scratch gunwarp cursor tools:
//
//   * Gun attach/detach arrives as IOKit notifications on the main run
//     loop (event-driven, no polling), so an unplugged gun stops cursor
//     control immediately.
//   * Cursor control is an explicit opt-in: the OmniEmu app writes the
//     flag file and the daemon watches it with a dispatch source.
//   * gunwarp survives only while [opt-in enabled] AND [>= 1 gun
//     present]. The moment either condition stops holding, every
//     gunwarp process dies, so it cannot pin the system cursor at the
//     screen edge forever.
//
// gunwarp processes are found by executable name (`gunwarp`, `gunwarp2`,
// `gunwarp3`, ...), never by a substring of their arguments; the rule
// lives in `GunWatchdogCore.isGunwarpExecutable`.
//
// All mutable state lives in globals touched only on the main thread: the
// IOKit notification port is scheduled on the main run loop and the flag
// watch dispatch source runs on the main queue, which the main run loop
// drains.

nonisolated(unsafe) private let notificationPort = IONotificationPortCreate(kIOMainPortDefault)

/// Registry entry IDs of the physical guns currently attached.
nonisolated(unsafe) private var gunEntryIDs: Set<UInt64> = []
/// Per-gun interest notifications, keyed by registry entry ID.
nonisolated(unsafe) private var interestNotifications: [UInt64: io_object_t] = [:]
/// Current cursor-control opt-in state, mirrored from the flag file.
nonisolated(unsafe) private var cursorControlEnabled = false
/// True while the initial attach enumeration drains; enforcement is
/// deferred until the true gun census is known.
nonisolated(unsafe) private var seeding = true
nonisolated(unsafe) private var matchNotification: io_object_t = 0
nonisolated(unsafe) private var flagWatchSource: DispatchSourceFileSystemObject?

/// `kIOMessageServiceIsTerminated` is a macro (`iokit_common_msg(0x010)`)
/// and is not imported into Swift. The expansion is
/// `err_system(0x38) | err_sub(0) | 0x010` = 0xE0000010.
private let serviceTerminatedMessage: UInt32 = 0xE0000010

// MARK: - Gun attach/detach

/// True when the service is a USB device with one of the physical gun
/// product IDs. The matching dictionary only filters on the class
/// (IOUSBHostDevice), so the product ID check lives here.
private func isPhysicalGun(_ service: io_service_t) -> Bool {
    guard let value = IORegistryEntryCreateCFProperty(
        service, "idProduct" as CFString, kCFAllocatorDefault, 0
    )?.takeRetainedValue() as? NSNumber else {
        return false
    }
    return GunWatchdogCore.physicalGunPIDs.contains(value.int32Value)
}

/// Fired for every IOUSBHostDevice that publishes or re-publishes.
private func matchCallback(_ refCon: UnsafeMutableRawPointer?, _ iterator: io_iterator_t) {
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        guard isPhysicalGun(service) else { continue }
        var entryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &entryID) == KERN_SUCCESS else { continue }
        registerInterest(service: service, entryID: entryID)
        guard gunEntryIDs.insert(entryID).inserted else { continue }
        NSLog("OmniEmuGunWatchdog: gun attached (entry 0x%llx)", entryID)
        if !seeding {
            enforce()
        }
    }
}

/// Fired once per registered gun when it terminates. The refCon carries
/// the registry entry ID so the gun can be identified without trusting
/// the (possibly dying) service object.
private func interestCallback(
    _ refCon: UnsafeMutableRawPointer?,
    _ service: io_service_t,
    _ messageType: UInt32,
    _ messageArgument: UnsafeMutableRawPointer?
) {
    IOObjectRelease(service)
    guard messageType == serviceTerminatedMessage, let refCon else { return }
    let entryID = UInt64(UInt(bitPattern: refCon))
    if let notification = interestNotifications.removeValue(forKey: entryID) {
        IOObjectRelease(notification)
    }
    guard gunEntryIDs.remove(entryID) != nil else { return }
    NSLog("OmniEmuGunWatchdog: gun detached (entry 0x%llx)", entryID)
    enforce()
}

private func registerInterest(service: io_service_t, entryID: UInt64) {
    guard interestNotifications[entryID] == nil else { return }
    var notification: io_object_t = 0
    let status = IOServiceAddInterestNotification(
        notificationPort,
        service,
        kIOGeneralInterest,
        interestCallback,
        UnsafeMutableRawPointer(bitPattern: UInt(entryID)),
        &notification
    )
    if status == KERN_SUCCESS {
        interestNotifications[entryID] = notification
    }
}

// MARK: - Policy enforcement

/// Applies the kill policy to the current state. gunwarp is only allowed
/// while cursor control is explicitly enabled AND at least one gun is
/// present.
private func enforce() {
    let gunsPresent = !gunEntryIDs.isEmpty
    if GunWatchdogCore.shouldKillGunwarp(gunsPresent: gunsPresent, cursorControlEnabled: cursorControlEnabled) {
        killGunwarps(gunsPresent: gunsPresent)
    }
}

/// Lists every process as "<pid> <executable>" lines; nil when `ps`
/// could not be launched (logged, and retried on the next enforcement).
private func processList() -> String? {
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/bin/ps")
    ps.arguments = GunWatchdogCore.processListArguments
    let pipe = Pipe()
    ps.standardOutput = pipe
    do {
        try ps.run()
    } catch {
        // waitUntilExit on a task that never launched raises an
        // Objective-C exception, which would take the daemon down.
        NSLog("OmniEmuGunWatchdog: cannot list processes: %@", error.localizedDescription)
        return nil
    }
    // Read before waiting: a full listing can exceed the pipe buffer, and
    // ps would then block on write while we block on its exit.
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    ps.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

/// SIGTERMs every gunwarp process and SIGKILLs survivors half a second
/// later. The daemon's own PID is excluded defensively.
private func killGunwarps(gunsPresent: Bool) {
    guard let listing = processList() else { return }
    let pids = GunWatchdogCore.gunwarpPIDs(processList: listing, excluding: getpid())
    for pid in pids {
        kill(pid, SIGTERM)
        NSLog("OmniEmuGunWatchdog: killing gunwarp pid %d (guns present: %d, cursor control: %d)",
              pid, gunsPresent ? 1 : 0, cursorControlEnabled ? 1 : 0)
    }
    guard !pids.isEmpty else { return }
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
        for pid in pids where kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }
}

// MARK: - Cursor-control opt-in flag

/// Re-reads the flag file and re-applies the policy.
private func refreshFlag() {
    let next = GunWatchdogCore.cursorControlEnabled(
        flagContents: GunCursorFlagStore(files: FileSystemImpl()).readContents()
    )
    if next != cursorControlEnabled {
        NSLog("OmniEmuGunWatchdog: cursor control %@", next ? "enabled" : "disabled")
    }
    cursorControlEnabled = next
    enforce()
}

/// Watches the flag file's directory with a dispatch source. The app
/// writes the flag atomically (replace), which changes the directory
/// contents, so a `.write` event on the directory covers create, replace
/// and delete of the flag without re-arming any watch.
private func armFlagWatch() {
    flagWatchSource?.cancel()
    flagWatchSource = nil
    let directory = (GunCursorFlagStore.path as NSString).deletingLastPathComponent
    let fd = open(directory, O_EVTONLY)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd,
        eventMask: [.write],
        queue: .main
    )
    source.setEventHandler {
        refreshFlag()
    }
    source.setCancelHandler {
        close(fd)
    }
    source.resume()
    flagWatchSource = source
}

// MARK: - Setup

private func start() {
    CFRunLoopAddSource(
        CFRunLoopGetMain(),
        IONotificationPortGetRunLoopSource(notificationPort).takeUnretainedValue(),
        .defaultMode
    )

    // Class-only match: every IOUSBHostDevice, filtered by product ID in
    // the callback. Avoids depending on the exact spelling of the USB
    // property keys in the matching dictionary.
    let matching: [String: Any] = [kIOProviderClassKey: "IOUSBHostDevice"]
    let status = IOServiceAddMatchingNotification(
        notificationPort,
        kIOMatchedNotification,
        matching as CFDictionary,
        matchCallback,
        nil,
        &matchNotification
    )
    if status == KERN_SUCCESS {
        // Drain the iterator the registration returned: devices that
        // attached before the daemon started arrive here, so the first
        // enforcement sees the true gun census — and IOKit only arms the
        // notification once its iterator has been emptied.
        matchCallback(nil, matchNotification)
    } else {
        NSLog("OmniEmuGunWatchdog: gun attach notification failed (%#x)", status)
    }
    seeding = false

    refreshFlag()
    armFlagWatch()
}

start()
RunLoop.main.run()
