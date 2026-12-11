#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "MamerGunHIDShared.h"
#include "MamerGunHIDRoot.h"
#include "MamerGunHIDVirtualDevice.h"
#include "MamerGunHIDSwallow.h"

// Process-wide gun registry. The dext is one process
// (IOUserServerOneProcess), so plain C++ statics are shared by every
// service instance; every interface of a physical gun resolves the same
// slot by USB location ID. See MamerGunHIDShared.h for the ownership
// scheme.
//
// Threading: each IOService instance runs on its OWN default dispatch
// queue. Start/Stop/handleReport of the two guns' interfaces and
// setReport of the virtual devices therefore interleave freely, and
// everything below is guarded by gRegistryLock. Critical sections only
// touch this table: no Create(), handleReport(), release() or logging
// happens while the lock is held.

struct MamerGunSlotEntry
{
    // Bound USB location, 0 while the slot is free. Slot index N feeds
    // slot number N + 1: slot 1 = virtual PIDs 0x6001/0x6011 and pad
    // "GamePad-9", slot 2 = 0x6002/0x6012 and "GamePad-10".
    uint64_t locationID = 0;
    // Attached MamerGunRealDevice instances (interfaces of the gun).
    uint32_t users = 0;
    // Virtual devices by MamerGunHIDDeviceKind; each non-null entry holds
    // the +1 reference from Create().
    MamerGunHIDVirtualDevice * devices[kMamerGunHIDKindCount] = {};
    // Instance that created (or is creating) the device of each kind.
    const void * creators[kMamerGunHIDKindCount] = {};
};

static MamerGunSlotEntry gSlots[kMamerGunSlotCount];

// Aim calibration per slot number. Separate from the slot storage on
// purpose: slots are cleared on detach, calibration must survive.
static MamerGunCalibration gCalibration[kMamerGunSlotCount];

// The registry lock. Created lazily with a compare-and-swap rather than
// only in MamerGunHIDRoot::Start: the root and the gun personalities
// match independently, so nothing guarantees the root starts before a
// gun's Start reaches the registry. The first caller allocates; a caller
// that loses the race frees its spare lock and uses the winner's. A C++
// static initializer was avoided on purpose (no dependency on static
// constructor ordering or guard support in the dext runtime). The lock
// is never freed: it must outlive every service in the process.
static IOLock * gRegistryLock = nullptr;

static IOLock * registryLock()
{
    IOLock * lock = __atomic_load_n(&gRegistryLock, __ATOMIC_SEQ_CST);
    if (lock != nullptr) {
        return lock;
    }
    IOLock * created = IOLockAlloc();
    if (created == nullptr) {
        return nullptr;
    }
    IOLock * expected = nullptr;
    if (__atomic_compare_exchange_n(&gRegistryLock, &expected, created, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
        return created;
    }
    // Another queue installed its lock first; `expected` now holds it.
    IOLockFree(created);
    return expected;
}

// Holds the registry lock for the enclosing scope, so no early return
// can leave it locked. held() is false when the lock could not be
// allocated; callers then fail closed without touching the table.
class MamerGunRegistryGuard
{
public:
    MamerGunRegistryGuard() : lock(registryLock())
    {
        if (lock != nullptr) {
            IOLockLock(lock);
        }
    }

    ~MamerGunRegistryGuard()
    {
        if (lock != nullptr) {
            IOLockUnlock(lock);
        }
    }

    MamerGunRegistryGuard(const MamerGunRegistryGuard &) = delete;
    MamerGunRegistryGuard & operator=(const MamerGunRegistryGuard &) = delete;

    bool held() const
    {
        return lock != nullptr;
    }

private:
    IOLock * lock;
};

static bool isValidSlot(uint32_t slot)
{
    return slot >= 1 && slot <= kMamerGunSlotCount;
}

struct MamerGunHIDRoot_IVars
{
};

bool MamerGunHIDRoot::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(MamerGunHIDRoot_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void MamerGunHIDRoot::free()
{
    IOSafeDeleteNULL(ivars, MamerGunHIDRoot_IVars, 1);
    super::free();
}

kern_return_t
IMPL(MamerGunHIDRoot, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }
    // Pin the swallow class: it is referenced only from its matching
    // personalities, so without this the linker drops the object file
    // and the class never registers with the server.
    (void)MamerGunHIDSwallow_Class;
    // Create the registry lock up front when the root does start first;
    // the registry also creates it on demand (see registryLock).
    if (!MamerGunRegistryPrepare()) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: registry lock allocation failed; guns cannot attach");
    }
    os_log(OS_LOG_DEFAULT, "MamerGunHID: root service started");
    ret = RegisterService();
    if (ret != kIOReturnSuccess) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: root RegisterService failed (%#x)", ret);
    }
    return kIOReturnSuccess;
}

kern_return_t
IMPL(MamerGunHIDRoot, Stop)
{
    os_log(OS_LOG_DEFAULT, "MamerGunHID: root service stopped");
    return super::Stop(provider, SUPERDISPATCH);
}

// Registry accessors used by MamerGunRealDevice and
// MamerGunHIDVirtualDevice. Callers run on different dispatch queues
// (one per service instance), so every accessor takes the registry lock.

bool MamerGunRegistryPrepare()
{
    return registryLock() != nullptr;
}

// Resolves and binds the registry slot for a gun: PID 0x5750 is gun 1,
// PID 0x5751 is gun 2, anything else takes the first free slot.
// Replugging or process restarts cannot swap the two guns' virtual
// devices.
//
// Firmware variants exist where BOTH guns enumerate with the same PID
// (two 0x5750 devices seen in the field). A slot already bound to a
// DIFFERENT location is never reused: that would funnel both guns'
// reports into one virtual pair and leave the second gun without any
// virtual devices. For the same reason a gun that finds every slot
// taken gets kMamerGunInvalidSlot (its Start fails) instead of sharing
// one.
uint32_t MamerGunRegistryAttach(uint64_t locationID, uint32_t productID)
{
    if (locationID == 0) {
        return kMamerGunInvalidSlot;
    }
    MamerGunRegistryGuard guard;
    if (!guard.held()) {
        return kMamerGunInvalidSlot;
    }

    // A location that is already bound keeps its slot: all interfaces of
    // one gun must land in the same slot, wherever its PID would point.
    uint32_t index = UINT32_MAX;
    for (uint32_t candidate = 0; candidate < kMamerGunSlotCount; candidate++) {
        if (gSlots[candidate].locationID == locationID) {
            index = candidate;
            break;
        }
    }
    if (index == UINT32_MAX) {
        // Preferred slot by PID, when it is free.
        uint32_t preferred = (productID == kMamerGunPhysicalProductIDGun1) ? 0
            : ((productID == kMamerGunPhysicalProductIDGun2) ? 1 : UINT32_MAX);
        if (preferred != UINT32_MAX && gSlots[preferred].locationID == 0) {
            index = preferred;
        }
    }
    if (index == UINT32_MAX) {
        // Unknown PID, or the preferred slot belongs to a different
        // physical gun: first free slot.
        for (uint32_t candidate = 0; candidate < kMamerGunSlotCount; candidate++) {
            if (gSlots[candidate].locationID == 0) {
                index = candidate;
                break;
            }
        }
    }
    if (index == UINT32_MAX) {
        // More guns than slots.
        return kMamerGunInvalidSlot;
    }
    gSlots[index].locationID = locationID;
    gSlots[index].users++;
    return index + 1;
}

void MamerGunRegistryDetach(uint32_t slot, const void * owner)
{
    // Devices leave the table under the lock and are released after it
    // is dropped: release() may free the object and call into the kernel.
    MamerGunHIDVirtualDevice * removed[kMamerGunHIDKindCount] = {};
    {
        MamerGunRegistryGuard guard;
        if (!guard.held() || !isValidSlot(slot)) {
            return;
        }
        MamerGunSlotEntry & entry = gSlots[slot - 1];
        if (entry.users == 0) {
            return;
        }
        entry.users--;
        bool lastUser = (entry.users == 0);
        for (uint32_t kind = 0; kind < kMamerGunHIDKindCount; kind++) {
            // The creator takes its own devices with it (they are its
            // IOKit children and terminate with it). The last user also
            // sweeps anything left, so a freed slot is always empty.
            if (entry.creators[kind] == owner || lastUser) {
                removed[kind] = entry.devices[kind];
                entry.devices[kind] = nullptr;
                entry.creators[kind] = nullptr;
            }
        }
        if (lastUser) {
            // A re-attach of the gun must recreate its devices rather
            // than reuse a stale binding.
            entry.locationID = 0;
        }
    }
    for (uint32_t kind = 0; kind < kMamerGunHIDKindCount; kind++) {
        OSSafeReleaseNULL(removed[kind]);
    }
}

bool MamerGunRegistryClaimDevice(uint32_t slot, uint32_t kind, const void * owner)
{
    MamerGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot) || kind >= kMamerGunHIDKindCount) {
        return false;
    }
    MamerGunSlotEntry & entry = gSlots[slot - 1];
    if (entry.users == 0 || entry.devices[kind] != nullptr || entry.creators[kind] != nullptr) {
        return false;
    }
    entry.creators[kind] = owner;
    return true;
}

void MamerGunRegistryInstallDevice(uint32_t slot, uint32_t kind, const void * owner, DRIVERKIT_CONSUMED MamerGunHIDVirtualDevice * device)
{
    {
        MamerGunRegistryGuard guard;
        if (guard.held() && isValidSlot(slot) && kind < kMamerGunHIDKindCount) {
            MamerGunSlotEntry & entry = gSlots[slot - 1];
            if (entry.creators[kind] == owner && entry.devices[kind] == nullptr) {
                if (device != nullptr) {
                    // The slot takes over the caller's +1 reference.
                    entry.devices[kind] = device;
                } else {
                    entry.creators[kind] = nullptr;
                }
                return;
            }
        }
    }
    // No matching claim (must not happen: claims are only dropped by
    // their owner). Drop the caller's reference outside the lock.
    if (device != nullptr) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: slot %u kind %u install without claim; dropping device", slot, kind);
        device->release();
    }
}

bool MamerGunRegistryHasDevice(uint32_t slot, uint32_t kind)
{
    MamerGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot) || kind >= kMamerGunHIDKindCount) {
        return false;
    }
    const MamerGunSlotEntry & entry = gSlots[slot - 1];
    return entry.devices[kind] != nullptr || entry.creators[kind] != nullptr;
}

static MamerGunHIDVirtualDevice * retained(MamerGunHIDVirtualDevice * device)
{
    if (device != nullptr) {
        device->retain();
    }
    return device;
}

void MamerGunRegistryCopyDevices(uint32_t slot, MamerGunSlotDevices * devices)
{
    if (devices == nullptr) {
        return;
    }
    *devices = MamerGunSlotDevices();
    MamerGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot)) {
        return;
    }
    // retain() under the lock is what keeps a device alive across a
    // concurrent Detach on another queue.
    const MamerGunSlotEntry & entry = gSlots[slot - 1];
    devices->mouse = retained(entry.devices[MamerGunHIDKindMouse]);
    devices->stick = retained(entry.devices[MamerGunHIDKindJoystick]);
    devices->pad = retained(entry.devices[MamerGunHIDKindPad]);
}

void MamerGunSlotDevicesRelease(MamerGunSlotDevices * devices)
{
    if (devices == nullptr) {
        return;
    }
    OSSafeReleaseNULL(devices->mouse);
    OSSafeReleaseNULL(devices->stick);
    OSSafeReleaseNULL(devices->pad);
}

void MamerGunCalibrationSet(uint32_t slot, const MamerGunCalibration & calibration)
{
    if (!isValidSlot(slot)) {
        return;
    }
    {
        MamerGunRegistryGuard guard;
        if (!guard.held()) {
            return;
        }
        gCalibration[slot - 1] = calibration;
    }
    os_log(OS_LOG_DEFAULT, "MamerGunHID: slot %u calibration %{public}s x %u..%u y %u..%u", slot,
        calibration.valid ? "set" : "cleared",
        (unsigned)calibration.xMin, (unsigned)calibration.xMax,
        (unsigned)calibration.yMin, (unsigned)calibration.yMax);
}

// Returns a copy taken under the lock, so a concurrent Set can never be
// observed half-written.
MamerGunCalibration MamerGunCalibrationGet(uint32_t slot)
{
    if (!isValidSlot(slot)) {
        return MamerGunCalibration();
    }
    MamerGunRegistryGuard guard;
    if (!guard.held()) {
        return MamerGunCalibration();
    }
    return gCalibration[slot - 1];
}
