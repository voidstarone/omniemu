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
    // Mouse buttons from the last rid 1 report (3 bits).
    uint8_t mouseButtons = 0;
    // Stick buttons B4...B7 decoded from keyboard reports (reload, aux,
    // aux2, d-pad press).
    uint32_t keyButtons = 0;
    // Hat direction decoded from the keyboard d-pad keys; 0x0F centered.
    uint8_t hatValue = 0x0F;
    uint32_t keyboardReportCount = 0;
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
    if (ivars->slot->mouse == nullptr || ivars->slot->stick == nullptr) {
        // Half-created pair: a real device without its virtual children
        // forwards reports nowhere and blocks a retry. Fail Start so the
        // kernel re-matches the interface with a fresh instance.
        os_log(OS_LOG_DEFAULT, "MamerGunHID: virtual pair incomplete for location 0x%llx (mouse %p, stick %p); failing Start for re-match",
            locationID, ivars->slot->mouse, ivars->slot->stick);
        MamerGunRegistryReleaseLocation(locationID);
        ivars->locationID = 0;
        ivars->slot = nullptr;
        return kIOReturnError;
    }

    os_log(OS_LOG_DEFAULT, "MamerGunHID: real gun attached (location 0x%llx, slot %u)", locationID, slot);
    return kIOReturnSuccess;
}

kern_return_t
IMPL(MamerGunRealDevice, Stop)
{
    os_log(OS_LOG_DEFAULT, "MamerGunHID: real gun detached");
    // Drop this gun's virtual pair BEFORE releasing the slot. The pair
    // pointers hold the +1 reference from Create(); nulling them without
    // release() leaves the services retained forever, so termination
    // never completes and the kernel-side chain shows up as
    // `!registered !matched inactive busy 2` zombies that pin the gun
    // interface for hours and block the next dext generation from
    // matching. The services themselves terminate through the provider
    // cascade (they are children of this service), which makes the
    // kernel send device-removed to every client (event system,
    // emulators) so they close cleanly.
    MamerGunSlot * slot = ivars->slot;
    if (slot != nullptr) {
        OSSafeReleaseNULL(slot->mouse);
        OSSafeReleaseNULL(slot->stick);
    }
    // Drop the slot binding: a re-attach of the gun must recreate the
    // pair rather than reuse dangling pointers.
    if (ivars->locationID != 0) {
        MamerGunRegistryReleaseLocation(ivars->locationID);
        ivars->locationID = 0;
    }
    ivars->slot = nullptr;
    return super::Stop(provider, SUPERDISPATCH);
}

// Decodes the gun's keyboard report (rid 2, boot-keyboard layout:
// [2][modifier][reserved][key0..key5]) into the hat direction and the
// stick button bits B4...B7. The mapping is player-agnostic: both DIP
// key sets land on the same hat/button positions, so the virtual stick
// looks identical whichever player position the gun is set to. Verified
// key sets (gun-buttons probe 2026-11-25): d-pad U/V/W/X (2P) and
// T/Y/←/→ (1P), reload 1/2, aux/hold 6 (both players; manual's 8 wrong),
// aux 3/4, d-pad press Q/S.
void MamerGunRealDevice::decodeKeyboardReport(const uint8_t * report)
{
    uint32_t keyButtons = 0;
    uint8_t hat = 0x0F;
    for (int i = 3; i < 8; i++) {
        switch (report[i]) {
            case 0x17: case 0x18: hat = 0; break; // T / U -> north
            case 0x1C: case 0x19: hat = 4; break; // Y / V -> south
            case 0x50: case 0x1A: hat = 6; break; // left / W -> west
            case 0x4F: case 0x1B: hat = 2; break; // right / X -> east
            case 0x14: case 0x16: keyButtons |= (1 << 6); break; // Q / S -> B7 (d-pad press)
            case 0x1E: case 0x1F: keyButtons |= (1 << 3); break; // 1 / 2 -> B4 (reload)
            case 0x23: case 0x25: keyButtons |= (1 << 4); break; // 6 / 8 -> B5 (aux/hold)
            case 0x20: case 0x21: keyButtons |= (1 << 5); break; // 3 / 4 -> B6 (aux)
            default: break;
        }
    }
    if (ivars->keyboardReportCount < 50) {
        ivars->keyboardReportCount++;
        os_log(OS_LOG_DEFAULT, "MamerGunHID: kbd[%u] bytes=%02x %02x %02x %02x %02x %02x %02x %02x hat=%u buttons=%#x",
            (unsigned)ivars->keyboardReportCount,
            (unsigned)report[0], (unsigned)report[1], (unsigned)report[2],
            (unsigned)report[3], (unsigned)report[4], (unsigned)report[5],
            (unsigned)report[6], (unsigned)report[7],
            (unsigned)hat, (unsigned)keyButtons);
    }
    ivars->keyButtons = keyButtons;
    ivars->hatValue = hat;
}

// Builds the mouse and stick reports from the current state and sends
// them to the gun's virtual pair. Mouse buttons come from the mouse
// report; stick buttons B4...B7 and the hat come from the decoded
// keyboard state, so keys survive into the virtual devices even though
// the base-class dispatch never runs.
void MamerGunRealDevice::forwardReports(uint64_t timestamp)
{
    uint8_t mouseReport[6] = {
        1,
        (uint8_t)(ivars->mouseButtons & 0x07),
        (uint8_t)(ivars->lastX & 0xFF),
        (uint8_t)(ivars->lastX >> 8),
        (uint8_t)(ivars->lastY & 0xFF),
        (uint8_t)(ivars->lastY >> 8),
    };
    uint8_t stickButtons = (uint8_t)((ivars->mouseButtons & 0x07) | ivars->keyButtons);
    uint8_t stickReport[7] = {
        1,
        (uint8_t)(ivars->lastX & 0xFF),
        (uint8_t)(ivars->lastX >> 8),
        (uint8_t)(ivars->lastY & 0xFF),
        (uint8_t)(ivars->lastY >> 8),
        stickButtons,
        (uint8_t)(ivars->hatValue & 0x0F),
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

// Reads a raw report from the gun and forwards a normalized copy into
// both virtual devices of the gun's slot. Mouse (rid 1) and joystick
// (rid 3) reports share the layout; keyboard (rid 2) reports feed the
// stick's hat and upper button bits. The base-class handleReport is
// deliberately NOT called: no events ever reach the system event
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
    if (reportLength < 1) {
        return;
    }

    uint8_t reportByte = report[0];
    if (reportByte == 2) {
        // Keyboard report; boot layout needs at least 8 bytes.
        if (reportLength >= 8) {
            decodeKeyboardReport(report);
            forwardReports(timestamp);
        }
        return;
    }
    if (reportByte != 1 && reportByte != 3) {
        return;
    }
    if (reportLength < kGunMouseReportSize) {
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
    ivars->mouseButtons = buttons;

    forwardReports(timestamp);
}
