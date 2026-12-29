#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "OmniEmuGunHIDShared.h"
#include "OmniEmuGunHIDRoot.h"
#include "OmniEmuGunHIDVirtualDevice.h"
#include "OmniEmuGunHIDSwallow.h"

// Process-wide gun registry. The dext is one process
// (IOUserServerOneProcess), so plain C++ statics are shared by every
// service instance; every interface of a physical gun resolves the same
// slot by USB location ID. See OmniEmuGunHIDShared.h for the ownership
// scheme.
//
// Threading: each IOService instance runs on its OWN default dispatch
// queue. Start/Stop/handleReport of the two guns' interfaces and
// setReport of the virtual devices therefore interleave freely, and
// everything below is guarded by gRegistryLock. Critical sections only
// touch this table: no Create(), handleReport(), release() or logging
// happens while the lock is held.

struct OmniEmuGunSlotEntry
{
    // Bound USB location, 0 while the slot is free. Slot index N feeds
    // slot number N + 1: slot 1 = virtual PIDs 0x6001/0x6011 and pad
    // "GamePad-9", slot 2 = 0x6002/0x6012 and "GamePad-10".
    uint64_t locationID = 0;
    // Attached OmniEmuGunRealDevice instances (interfaces of the gun).
    uint32_t users = 0;
    // Virtual devices by OmniEmuGunHIDDeviceKind; each non-null entry holds
    // the +1 reference from Create().
    OmniEmuGunHIDVirtualDevice * devices[kOmniEmuGunHIDKindCount] = {};
    // Instance that created (or is creating) the device of each kind.
    const void * creators[kOmniEmuGunHIDKindCount] = {};
};

static OmniEmuGunSlotEntry gSlots[kOmniEmuGunSlotCount];

// Aim calibration per slot number. Separate from the slot storage on
// purpose: slots are cleared on detach, calibration must survive.
static OmniEmuGunCalibration gCalibration[kOmniEmuGunSlotCount];

// The registry lock. Created lazily with a compare-and-swap rather than
// only in OmniEmuGunHIDRoot::Start: the root and the gun personalities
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
class OmniEmuGunRegistryGuard
{
public:
    OmniEmuGunRegistryGuard() : lock(registryLock())
    {
        if (lock != nullptr) {
            IOLockLock(lock);
        }
    }

    ~OmniEmuGunRegistryGuard()
    {
        if (lock != nullptr) {
            IOLockUnlock(lock);
        }
    }

    OmniEmuGunRegistryGuard(const OmniEmuGunRegistryGuard &) = delete;
    OmniEmuGunRegistryGuard & operator=(const OmniEmuGunRegistryGuard &) = delete;

    bool held() const
    {
        return lock != nullptr;
    }

private:
    IOLock * lock;
};

static bool isValidSlot(uint32_t slot)
{
    return slot >= 1 && slot <= kOmniEmuGunSlotCount;
}

struct OmniEmuGunHIDRoot_IVars
{
};

bool OmniEmuGunHIDRoot::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(OmniEmuGunHIDRoot_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void OmniEmuGunHIDRoot::free()
{
    IOSafeDeleteNULL(ivars, OmniEmuGunHIDRoot_IVars, 1);
    super::free();
}

kern_return_t
IMPL(OmniEmuGunHIDRoot, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }
    // Pin the swallow class: it is referenced only from its matching
    // personalities, so without this the linker drops the object file
    // and the class never registers with the server.
    (void)OmniEmuGunHIDSwallow_Class;
    // Create the registry lock up front when the root does start first;
    // the registry also creates it on demand (see registryLock).
    if (!OmniEmuGunRegistryPrepare()) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: registry lock allocation failed; guns cannot attach");
    }
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: root service started");
    ret = RegisterService();
    if (ret != kIOReturnSuccess) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: root RegisterService failed (%#x)", ret);
    }
    return kIOReturnSuccess;
}

kern_return_t
IMPL(OmniEmuGunHIDRoot, Stop)
{
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: root service stopped");
    return super::Stop(provider, SUPERDISPATCH);
}

// Registry accessors used by OmniEmuGunRealDevice and
// OmniEmuGunHIDVirtualDevice. Callers run on different dispatch queues
// (one per service instance), so every accessor takes the registry lock.

bool OmniEmuGunRegistryPrepare()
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
// taken gets kOmniEmuGunInvalidSlot (its Start fails) instead of sharing
// one.
uint32_t OmniEmuGunRegistryAttach(uint64_t locationID, uint32_t productID)
{
    if (locationID == 0) {
        return kOmniEmuGunInvalidSlot;
    }
    OmniEmuGunRegistryGuard guard;
    if (!guard.held()) {
        return kOmniEmuGunInvalidSlot;
    }

    // A location that is already bound keeps its slot: all interfaces of
    // one gun must land in the same slot, wherever its PID would point.
    uint32_t index = UINT32_MAX;
    for (uint32_t candidate = 0; candidate < kOmniEmuGunSlotCount; candidate++) {
        if (gSlots[candidate].locationID == locationID) {
            index = candidate;
            break;
        }
    }
    if (index == UINT32_MAX) {
        // Preferred slot by PID, when it is free.
        uint32_t preferred = (productID == kOmniEmuGunPhysicalProductIDGun1) ? 0
            : ((productID == kOmniEmuGunPhysicalProductIDGun2) ? 1 : UINT32_MAX);
        if (preferred != UINT32_MAX && gSlots[preferred].locationID == 0) {
            index = preferred;
        }
    }
    if (index == UINT32_MAX) {
        // Unknown PID, or the preferred slot belongs to a different
        // physical gun: first free slot.
        for (uint32_t candidate = 0; candidate < kOmniEmuGunSlotCount; candidate++) {
            if (gSlots[candidate].locationID == 0) {
                index = candidate;
                break;
            }
        }
    }
    if (index == UINT32_MAX) {
        // More guns than slots.
        return kOmniEmuGunInvalidSlot;
    }
    gSlots[index].locationID = locationID;
    gSlots[index].users++;
    return index + 1;
}

void OmniEmuGunRegistryDetach(uint32_t slot, const void * owner)
{
    // Devices leave the table under the lock and are released after it
    // is dropped: release() may free the object and call into the kernel.
    OmniEmuGunHIDVirtualDevice * removed[kOmniEmuGunHIDKindCount] = {};
    {
        OmniEmuGunRegistryGuard guard;
        if (!guard.held() || !isValidSlot(slot)) {
            return;
        }
        OmniEmuGunSlotEntry & entry = gSlots[slot - 1];
        if (entry.users == 0) {
            return;
        }
        entry.users--;
        bool lastUser = (entry.users == 0);
        for (uint32_t kind = 0; kind < kOmniEmuGunHIDKindCount; kind++) {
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
    for (uint32_t kind = 0; kind < kOmniEmuGunHIDKindCount; kind++) {
        OSSafeReleaseNULL(removed[kind]);
    }
}

bool OmniEmuGunRegistryClaimDevice(uint32_t slot, uint32_t kind, const void * owner)
{
    OmniEmuGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot) || kind >= kOmniEmuGunHIDKindCount) {
        return false;
    }
    OmniEmuGunSlotEntry & entry = gSlots[slot - 1];
    if (entry.users == 0 || entry.devices[kind] != nullptr || entry.creators[kind] != nullptr) {
        return false;
    }
    entry.creators[kind] = owner;
    return true;
}

void OmniEmuGunRegistryInstallDevice(uint32_t slot, uint32_t kind, const void * owner, DRIVERKIT_CONSUMED OmniEmuGunHIDVirtualDevice * device)
{
    {
        OmniEmuGunRegistryGuard guard;
        if (guard.held() && isValidSlot(slot) && kind < kOmniEmuGunHIDKindCount) {
            OmniEmuGunSlotEntry & entry = gSlots[slot - 1];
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
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u kind %u install without claim; dropping device", slot, kind);
        device->release();
    }
}

bool OmniEmuGunRegistryHasDevice(uint32_t slot, uint32_t kind)
{
    OmniEmuGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot) || kind >= kOmniEmuGunHIDKindCount) {
        return false;
    }
    const OmniEmuGunSlotEntry & entry = gSlots[slot - 1];
    return entry.devices[kind] != nullptr || entry.creators[kind] != nullptr;
}

static OmniEmuGunHIDVirtualDevice * retained(OmniEmuGunHIDVirtualDevice * device)
{
    if (device != nullptr) {
        device->retain();
    }
    return device;
}

void OmniEmuGunRegistryCopyDevices(uint32_t slot, OmniEmuGunSlotDevices * devices)
{
    if (devices == nullptr) {
        return;
    }
    *devices = OmniEmuGunSlotDevices();
    OmniEmuGunRegistryGuard guard;
    if (!guard.held() || !isValidSlot(slot)) {
        return;
    }
    // retain() under the lock is what keeps a device alive across a
    // concurrent Detach on another queue.
    const OmniEmuGunSlotEntry & entry = gSlots[slot - 1];
    devices->mouse = retained(entry.devices[OmniEmuGunHIDKindMouse]);
    devices->stick = retained(entry.devices[OmniEmuGunHIDKindJoystick]);
    devices->pad = retained(entry.devices[OmniEmuGunHIDKindPad]);
}

void OmniEmuGunSlotDevicesRelease(OmniEmuGunSlotDevices * devices)
{
    if (devices == nullptr) {
        return;
    }
    OSSafeReleaseNULL(devices->mouse);
    OSSafeReleaseNULL(devices->stick);
    OSSafeReleaseNULL(devices->pad);
}

void OmniEmuGunCalibrationSet(uint32_t slot, const OmniEmuGunCalibration & calibration)
{
    if (!isValidSlot(slot)) {
        return;
    }
    {
        OmniEmuGunRegistryGuard guard;
        if (!guard.held()) {
            return;
        }
        gCalibration[slot - 1] = calibration;
    }
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u calibration %{public}s x %u..%u y %u..%u", slot,
        calibration.valid ? "set" : "cleared",
        (unsigned)calibration.xMin, (unsigned)calibration.xMax,
        (unsigned)calibration.yMin, (unsigned)calibration.yMax);
}

// Returns a copy taken under the lock, so a concurrent Set can never be
// observed half-written.
OmniEmuGunCalibration OmniEmuGunCalibrationGet(uint32_t slot)
{
    if (!isValidSlot(slot)) {
        return OmniEmuGunCalibration();
    }
    OmniEmuGunRegistryGuard guard;
    if (!guard.held()) {
        return OmniEmuGunCalibration();
    }
    return gCalibration[slot - 1];
}
