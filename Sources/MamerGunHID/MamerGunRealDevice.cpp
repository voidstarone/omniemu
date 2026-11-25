#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "MamerGunHIDShared.h"
#include "MamerGunHIDVirtualDevice.h"
#include "MamerGunRealDevice.h"

// The gun's mouse report (report ID 1) layout, matching the real
// descriptor: one button byte then X and Y as little-endian 16-bit
// absolute values.
#define kGunMouseReportSize 6
// Report ID 3 (joystick collection, gamepad mode) mirrors the same
// layout; its axes are normalized identically.
#define kGunStickReportSize 6

// Forward declaration of the process-wide gun registry (defined in
// MamerGunHIDRoot.cpp). One slot per physical gun; each slot owns the
// virtual device pair.
struct MamerGunSlot
{
    MamerGunHIDVirtualDevice * mouse = nullptr;
    MamerGunHIDVirtualDevice * stick = nullptr;
    uint32_t slotNumber = 0;
};

struct MamerGunRealDevice_IVars
{
    MamerGunSlot * slot = nullptr;
    uint64_t locationID = 0;
    uint32_t pendingSlot = 0;
    uint32_t pendingKind = 0;
    uint32_t lastX = 0;
    uint32_t lastY = 0;
    bool reportedOnce = false;
    uint32_t rawReportCount = 0;
};

bool MamerGunRealDevice::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(MamerGunRealDevice_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void MamerGunRealDevice::free()
{
    IOSafeDeleteNULL(ivars, MamerGunRealDevice_IVars, 1);
    super::free();
}

// The gun registry lives in the root service translation unit; the
// methods are plain C++ so any instance in this dext can reach it.
uint32_t MamerGunRegistrySlotForLocation(uint64_t locationID, uint32_t productID);
MamerGunSlot * MamerGunRegistryPairForSlot(uint32_t slot);
void MamerGunRegistryReleaseLocation(uint64_t locationID);

void MamerGunRealDevice::setPendingSlot(uint32_t slot, uint32_t kind)
{
    ivars->pendingSlot = slot;
    ivars->pendingKind = kind;
}

uint32_t MamerGunRealDevice::pendingSlot()
{
    return ivars->pendingSlot;
}

uint32_t MamerGunRealDevice::pendingKind()
{
    return ivars->pendingKind;
}

// Creates one virtual device from a named property dict in this
// device's personality, then pins its slot/kind. The slot and kind are
// staged on this service BEFORE Create(), because the created device
// starts (and publishes its description) during Create(); its
// handleStart reads the staged values back from the provider.
static MamerGunHIDVirtualDevice *
createVirtualDevice(MamerGunRealDevice * parent, const char * propertiesKey, uint32_t slot, uint32_t kind)
{
    parent->setPendingSlot(slot, kind);
    IOService * service = nullptr;
    kern_return_t ret = parent->Create(parent, propertiesKey, &service);
    parent->setPendingSlot(0, 0);
    if (ret != kIOReturnSuccess || service == nullptr) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: Create(%{public}s) failed (%#x)", propertiesKey, ret);
        return nullptr;
    }
    MamerGunHIDVirtualDevice * device = OSDynamicCast(MamerGunHIDVirtualDevice, service);
    if (device == nullptr) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: OSDynamicCast failed for %{public}s", propertiesKey);
        service->release();
        return nullptr;
    }
    return device;
}

kern_return_t
IMPL(MamerGunRealDevice, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }

    // The provider is the gun's IOHIDInterface nub; it carries the USB
    // location ID under the capitalized "LocationID" key.
    uint64_t locationID = 0;
    OSContainer * locationProperty = nullptr;
    provider->SearchProperty("LocationID", "IOService", 0, &locationProperty);
    OSNumber * locationNumber = OSDynamicCast(OSNumber, locationProperty);
    if (locationNumber != nullptr) {
        locationID = locationNumber->unsigned64BitValue();
    }
    OSSafeReleaseNULL(locationProperty);
    if (locationID == 0) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: gun interface without LocationID; ignoring");
        return kIOReturnSuccess;
    }

    // The provider nub carries the USB product ID under "ProductID".
    uint32_t productID = 0;
    OSContainer * productProperty = nullptr;
    provider->SearchProperty("ProductID", "IOService", 0, &productProperty);
    OSNumber * productNumber = OSDynamicCast(OSNumber, productProperty);
    if (productNumber != nullptr) {
        productID = productNumber->unsigned32BitValue();
    }
    OSSafeReleaseNULL(productProperty);

    uint32_t slot = MamerGunRegistrySlotForLocation(locationID, productID);
    ivars->locationID = locationID;
    ivars->slot = MamerGunRegistryPairForSlot(slot);
    if (ivars->slot == nullptr) {
        os_log(OS_LOG_DEFAULT, "MamerGunHID: failed to allocate slot for location 0x%llx", locationID);
        return kIOReturnError;
    }
    // First interface of this gun: create its virtual device pair.
    if (ivars->slot->mouse == nullptr) {
        ivars->slot->mouse = createVirtualDevice(this, "VirtualMouseProperties", slot, MamerGunHIDKindMouse);
    }
    if (ivars->slot->stick == nullptr) {
        ivars->slot->stick = createVirtualDevice(this, "VirtualStickProperties", slot, MamerGunHIDKindJoystick);
    }

    os_log(OS_LOG_DEFAULT, "MamerGunHID: real gun attached (location 0x%llx, slot %u)", locationID, slot);
    return kIOReturnSuccess;
}

kern_return_t
IMPL(MamerGunRealDevice, Stop)
{
    os_log(OS_LOG_DEFAULT, "MamerGunHID: real gun detached");
    // Drop the slot's virtual-device pointers first: they are children
    // of this service and terminate with it, and a re-attach of the gun
    // must recreate the pair rather than reuse dangling pointers.
    if (ivars->locationID != 0) {
        MamerGunRegistryReleaseLocation(ivars->locationID);
        ivars->locationID = 0;
    }
    ivars->slot = nullptr;
    return super::Stop(provider, SUPERDISPATCH);
}

// Reads a raw report from the gun and forwards a normalized copy into
// both virtual devices of the gun's slot. Mouse (rid 1) and joystick
// (rid 3) reports share the layout; keyboard (rid 2) reports are
// ignored for now (aim and trigger only). The base-class handleReport
// is deliberately NOT called: no events ever reach the system event
// stream, so gun input cannot move the system cursor.
void MamerGunRealDevice::handleReport(
    uint64_t timestamp,
    uint8_t * report,
    uint32_t reportLength,
    IOHIDReportType reportType,
    uint32_t reportID)
{
    if (reportType != kIOHIDReportTypeInput || ivars->slot == nullptr) {
        return;
    }
    if (reportLength < kGunMouseReportSize) {
        return;
    }

    uint8_t reportByte = report[0];
    if (reportByte == 2) {
        return; // keyboard collection; unused for now
    }
    if (reportByte != 1 && reportByte != 3) {
        return;
    }

    uint8_t buttons = report[1];
    uint16_t x = (uint16_t)(report[2] | (report[3] << 8));
    uint16_t y = (uint16_t)(report[4] | (report[5] << 8));

    if (!ivars->reportedOnce) {
        ivars->reportedOnce = true;
        os_log(OS_LOG_DEFAULT, "MamerGunHID: first report (rid %u, buttons %#x, x %u, y %u)",
            (unsigned)reportByte, (unsigned)buttons, (unsigned)x, (unsigned)y);
    }
    if (ivars->rawReportCount < 200) {
        ivars->rawReportCount++;
        os_log(OS_LOG_DEFAULT, "MamerGunHID: raw[%u] rid=%u len=%u bytes=%02x %02x %02x %02x %02x %02x -> x=%u y=%u",
            (unsigned)ivars->rawReportCount, (unsigned)reportByte, (unsigned)reportLength,
            (unsigned)report[0], (unsigned)report[1], (unsigned)report[2],
            (unsigned)report[3], (unsigned)report[4], (unsigned)report[5],
            (unsigned)x, (unsigned)y);
    }

    // The gun reports 0..1023/0..767 in its own logical range; the
    // virtual devices run 0..4095. Scale X and Y on their own maxima so
    // the aspect stays intact (MAME maps to the screen aspect).
    ivars->lastX = (uint32_t)(((uint64_t)x * 4095) / 1023);
    ivars->lastY = (uint32_t)(((uint64_t)y * 4095) / 1023);

    // Mouse report: [rid, buttons(3)+pad, Xlo, Xhi, Ylo, Yhi].
    uint8_t mouseReport[6] = {
        1,
        (uint8_t)(buttons & 0x07),
        (uint8_t)(ivars->lastX & 0xFF),
        (uint8_t)(ivars->lastX >> 8),
        (uint8_t)(ivars->lastY & 0xFF),
        (uint8_t)(ivars->lastY >> 8),
    };
    // Stick report: [rid, Xlo, Xhi, Ylo, Yhi, buttons(8), hat(4)+pad].
    uint8_t stickReport[7] = {
        1,
        (uint8_t)(ivars->lastX & 0xFF),
        (uint8_t)(ivars->lastX >> 8),
        (uint8_t)(ivars->lastY & 0xFF),
        (uint8_t)(ivars->lastY >> 8),
        buttons,
        0x0F, // hat centered
    };

    if (ivars->slot->mouse != nullptr) {
        IOBufferMemoryDescriptor * buffer = nullptr;
        if (IOBufferMemoryDescriptor::Create(kIOMemoryDirectionOut, sizeof(mouseReport), 0, &buffer) == kIOReturnSuccess) {
            uint64_t bufferAddress = 0;
            uint64_t bufferLength = 0;
            if (buffer->Map(0, 0, 0, 0, &bufferAddress, &bufferLength) == kIOReturnSuccess &&
                bufferLength >= sizeof(mouseReport)) {
                memcpy(reinterpret_cast<void *>(bufferAddress), mouseReport, sizeof(mouseReport));
                ivars->slot->mouse->handleReport(timestamp, buffer, sizeof(mouseReport), kIOHIDReportTypeInput, 0);
            }
            OSSafeReleaseNULL(buffer);
        }
    }
    if (ivars->slot->stick != nullptr) {
        IOBufferMemoryDescriptor * buffer = nullptr;
        if (IOBufferMemoryDescriptor::Create(kIOMemoryDirectionOut, sizeof(stickReport), 0, &buffer) == kIOReturnSuccess) {
            uint64_t bufferAddress = 0;
            uint64_t bufferLength = 0;
            if (buffer->Map(0, 0, 0, 0, &bufferAddress, &bufferLength) == kIOReturnSuccess &&
                bufferLength >= sizeof(stickReport)) {
                memcpy(reinterpret_cast<void *>(bufferAddress), stickReport, sizeof(stickReport));
                ivars->slot->stick->handleReport(timestamp, buffer, sizeof(stickReport), kIOHIDReportTypeInput, 0);
            }
            OSSafeReleaseNULL(buffer);
        }
    }
}
