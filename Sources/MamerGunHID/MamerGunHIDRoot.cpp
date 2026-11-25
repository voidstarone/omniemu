#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "MamerGunHIDRoot.h"
#include "MamerGunHIDVirtualDevice.h"
#include "MamerGunHIDSwallow.h"

// Process-wide gun registry. The dext is one process, so a plain C++
// structure shared across all instances is safe; every interface of a
// physical gun resolves the same slot by USB location ID.
struct MamerGunSlot
{
    MamerGunHIDVirtualDevice * mouse = nullptr;
    MamerGunHIDVirtualDevice * stick = nullptr;
    uint32_t slotNumber = 0;
    uint64_t locationID = 0;
};

struct MamerGunRegistry
{
    // Two gun slots, fixed: slot 1 feeds virtual PIDs 0x6001/0x6011,
    // slot 2 feeds 0x6002/0x6012.
    MamerGunSlot slots[2] = {};
    uint32_t nextSlot = 0;
    // locationID -> slot index (0-based).
    uint64_t locations[2] = {};
};

static MamerGunRegistry gRegistry;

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
    os_log(OS_LOG_DEFAULT, "MamerGunHID: root service started");
    RegisterService();
    return kIOReturnSuccess;
}

kern_return_t
IMPL(MamerGunHIDRoot, Stop)
{
    os_log(OS_LOG_DEFAULT, "MamerGunHID: root service stopped");
    return super::Stop(provider, SUPERDISPATCH);
}

// Registry accessors used by MamerGunRealDevice. The dex is
// single-threaded with respect to these (Start and handleReport run on
// the device's dispatch queues), and slot assignment happens once per
// physical gun.

// Resolves the registry slot for a gun: PID 0x5750 is gun 1, PID
// 0x5751 is gun 2, anything else falls back to next-free-slot. The
// mapping is by product ID rather than plug order, so replugging or
// process restarts cannot swap the two guns' virtual devices.
uint32_t MamerGunRegistrySlotForLocation(uint64_t locationID, uint32_t productID)
{
    uint32_t index = (productID == 22352) ? 0 : ((productID == 22353) ? 1 : UINT32_MAX);
    if (index == UINT32_MAX) {
        if (gRegistry.nextSlot >= 2) {
            index = 0;
        } else {
            index = gRegistry.nextSlot++;
        }
    }
    gRegistry.locations[index] = locationID;
    gRegistry.slots[index].locationID = locationID;
    gRegistry.slots[index].slotNumber = index + 1;
    return index + 1;
}

// Returns the slot storage for a slot number; the virtual devices are
// created lazily by the real gun device that first claims the slot.
MamerGunSlot * MamerGunRegistryPairForSlot(uint32_t slot)
{
    if (slot < 1 || slot > 2) {
        return nullptr;
    }
    return &gRegistry.slots[slot - 1];
}

// Clears a gun's slot when its device detaches. The virtual device
// pointers are dropped here (the services are children of the real
// device and terminate with it) so a re-attach recreates the pair.
void MamerGunRegistryReleaseLocation(uint64_t locationID)
{
    for (uint32_t index = 0; index < 2; index++) {
        if (gRegistry.locations[index] == locationID) {
            gRegistry.locations[index] = 0;
            gRegistry.slots[index].mouse = nullptr;
            gRegistry.slots[index].stick = nullptr;
            gRegistry.slots[index].locationID = 0;
            gRegistry.slots[index].slotNumber = 0;
            return;
        }
    }
}
