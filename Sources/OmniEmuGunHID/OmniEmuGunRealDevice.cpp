#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "OmniEmuGunHIDShared.h"
#include "OmniEmuGunHIDVirtualDevice.h"
#include "OmniEmuGunRealDevice.h"

// Report IDs the physical gun sends. The mouse report (ID 1) matches the
// real descriptor: one button byte then X and Y as little-endian 16-bit
// absolute values, kGunMouseReportSize bytes with the ID. Report ID 3
// (joystick collection, gamepad mode) mirrors the same layout and size;
// its axes are normalized identically. Report ID 2 is the keyboard in
// boot layout, kGunKeyboardReportSize bytes with the ID.
static constexpr uint8_t kGunMouseReportID = 1;
static constexpr uint8_t kGunKeyboardReportID = 2;
static constexpr uint8_t kGunJoystickReportID = 3;
static constexpr uint32_t kGunMouseReportSize = 6;
static constexpr uint32_t kGunKeyboardReportSize = 8;

// Hat value for "no direction".
static constexpr uint8_t kGunHatCentered = 0x0F;

// Diagnostics budgets per instance (per gun interface, per boot).
static constexpr uint32_t kGunRawReportLogLimit = 200;
static constexpr uint32_t kGunKeyboardReportLogLimit = 50;
static constexpr uint32_t kGunSendFailureLogLimit = 20;

struct OmniEmuGunRealDevice_IVars
{
    // Registry slot number this instance is attached to (holds one user
    // count there), or kOmniEmuGunInvalidSlot. Only read and written on
    // this instance's own queue.
    uint32_t slot = kOmniEmuGunInvalidSlot;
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
    uint8_t hatValue = kGunHatCentered;
    uint32_t keyboardReportCount = 0;
    // Failed forwards into the virtual devices that were logged so far.
    uint32_t sendFailureCount = 0;
    // Center-sprung stick state for the virtual stick's Rx/Ry axes. The
    // spring center follows the aim slowly, so holding the gun still
    // centers the stick; deflecting the gun tilts it. Center is seeded on
    // the first aim report so plugging in never slams the stick.
    int32_t stickCenterX = 0;
    int32_t stickCenterY = 0;
    bool springCentered = false;
    int32_t stickRX = 0;
    int32_t stickRY = 0;
};

bool OmniEmuGunRealDevice::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(OmniEmuGunRealDevice_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void OmniEmuGunRealDevice::free()
{
    IOSafeDeleteNULL(ivars, OmniEmuGunRealDevice_IVars, 1);
    super::free();
}

// The gun registry lives in the root service translation unit; its
// functions are plain C++ (declared in OmniEmuGunHIDShared.h) so any
// instance in this dext can reach it.

void OmniEmuGunRealDevice::setPendingSlot(uint32_t slot, uint32_t kind)
{
    ivars->pendingSlot = slot;
    ivars->pendingKind = kind;
}

uint32_t OmniEmuGunRealDevice::pendingSlot()
{
    return ivars->pendingSlot;
}

uint32_t OmniEmuGunRealDevice::pendingKind()
{
    return ivars->pendingKind;
}

// Creates one virtual device from a named property dict in this
// device's personality, then pins its slot/kind. The slot and kind are
// staged on this service BEFORE Create(), because the created device
// starts (and publishes its description) during Create(); its
// handleStart reads the staged values back from the provider.
static OmniEmuGunHIDVirtualDevice *
createVirtualDevice(OmniEmuGunRealDevice * parent, const char * propertiesKey, uint32_t slot, uint32_t kind)
{
    parent->setPendingSlot(slot, kind);
    IOService * service = nullptr;
    kern_return_t ret = parent->Create(parent, propertiesKey, &service);
    parent->setPendingSlot(0, 0);
    if (ret != kIOReturnSuccess || service == nullptr) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: Create(%{public}s) failed (%#x)", propertiesKey, ret);
        return nullptr;
    }
    OmniEmuGunHIDVirtualDevice * device = OSDynamicCast(OmniEmuGunHIDVirtualDevice, service);
    if (device == nullptr) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: OSDynamicCast failed for %{public}s", propertiesKey);
        // The service was created and started; dropping our reference
        // alone would leave it attached. Terminate() is the documented
        // way to remove a service made with Create() (IOService.iig).
        kern_return_t terminateRet = service->Terminate(0);
        if (terminateRet != kIOReturnSuccess) {
            os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: Terminate(%{public}s) failed (%#x)", propertiesKey, terminateRet);
        }
        service->release();
        return nullptr;
    }
    return device;
}

// Creates the slot's `kind` device as a child of `parent` unless it
// already exists or another interface of the same gun is creating it.
// The claim is taken under the registry lock, Create() runs unlocked,
// and the result (device or failure) is handed back to the registry.
static void
ensureVirtualDevice(OmniEmuGunRealDevice * parent, const char * propertiesKey, uint32_t slot, uint32_t kind)
{
    if (!OmniEmuGunRegistryClaimDevice(slot, kind, parent)) {
        return;
    }
    OmniEmuGunHIDVirtualDevice * device = createVirtualDevice(parent, propertiesKey, slot, kind);
    OmniEmuGunRegistryInstallDevice(slot, kind, parent, device);
}

// Reads a numeric property from the provider nub. Returns 0 when the
// property is missing or not a number; a failed lookup is logged.
static uint64_t
copyProviderNumber(IOService * provider, const char * name)
{
    uint64_t value = 0;
    OSContainer * property = nullptr;
    kern_return_t ret = provider->SearchProperty(name, "IOService", 0, &property);
    if (ret != kIOReturnSuccess) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: SearchProperty(%{public}s) failed (%#x)", name, ret);
    }
    OSNumber * number = OSDynamicCast(OSNumber, property);
    if (number != nullptr) {
        value = number->unsigned64BitValue();
    }
    OSSafeReleaseNULL(property);
    return value;
}

kern_return_t
IMPL(OmniEmuGunRealDevice, Start)
{
    kern_return_t ret = super::Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        return ret;
    }

    // From here on every failure must call the superclass Stop before
    // returning (IOUserHIDEventService.iig: "If ... the child encounters
    // an error in Start after the parent's Start has been called, Stop
    // must immediately be called"). Our own Stop is not used for that:
    // each failure path below unwinds exactly what it set up, and
    // ivars->slot stays invalid so nothing is detached twice.

    // The provider is the gun's IOHIDInterface nub; it carries the USB
    // location ID under the capitalized "LocationID" key.
    uint64_t locationID = copyProviderNumber(provider, "LocationID");
    if (locationID == 0) {
        // Without a location the gun cannot be bound to a slot, and an
        // attached instance without a slot would swallow every report.
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: gun interface without LocationID; failing Start");
        Stop(provider, SUPERDISPATCH);
        return kIOReturnNotFound;
    }

    // The provider nub carries the USB product ID under "ProductID". A
    // missing ID is not fatal: the gun then takes the first free slot.
    uint32_t productID = (uint32_t)copyProviderNumber(provider, "ProductID");
    if (productID == 0) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: gun interface without ProductID (location 0x%llx); using first free slot",
            locationID);
    }

    // Adds this instance as a user of the gun's slot.
    uint32_t slot = OmniEmuGunRegistryAttach(locationID, productID);
    if (slot == kOmniEmuGunInvalidSlot) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: no free slot for location 0x%llx (product %#x); failing Start",
            locationID, productID);
        Stop(provider, SUPERDISPATCH);
        return kIOReturnNoResources;
    }

    // First interface of this gun: create its virtual devices.
    ensureVirtualDevice(this, "VirtualMouseProperties", slot, OmniEmuGunHIDKindMouse);
    ensureVirtualDevice(this, "VirtualStickProperties", slot, OmniEmuGunHIDKindJoystick);
    ensureVirtualDevice(this, "VirtualPadProperties", slot, OmniEmuGunHIDKindPad);

    // The pad only serves SDL player-index binding; a gun without it
    // still works everywhere else, so it never fails Start.
    if (!OmniEmuGunRegistryHasDevice(slot, OmniEmuGunHIDKindPad)) {
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: pad not created for location 0x%llx; index-bound emulators lose this gun",
            locationID);
    }
    bool hasMouse = OmniEmuGunRegistryHasDevice(slot, OmniEmuGunHIDKindMouse);
    bool hasStick = OmniEmuGunRegistryHasDevice(slot, OmniEmuGunHIDKindJoystick);
    if (!hasMouse || !hasStick) {
        // Half-created pair: a real device without its virtual children
        // forwards reports nowhere and blocks a retry. Fail Start so the
        // kernel re-matches the interface with a fresh instance. Detach
        // drops this instance's user count and releases the devices it
        // created (all of them when it was the slot's only user).
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: virtual pair incomplete for location 0x%llx (mouse %d, stick %d); failing Start for re-match",
            locationID, (int)hasMouse, (int)hasStick);
        OmniEmuGunRegistryDetach(slot, this);
        Stop(provider, SUPERDISPATCH);
        return kIOReturnError;
    }

    ivars->slot = slot;
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: real gun attached (location 0x%llx, slot %u)", locationID, slot);
    return kIOReturnSuccess;
}

kern_return_t
IMPL(OmniEmuGunRealDevice, Stop)
{
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: real gun detached");
    // Leave the slot BEFORE the superclass Stop. Detach releases the
    // virtual devices this instance created: the slot holds their +1
    // reference from Create(), and dropping the pointers without
    // release() leaves the services retained forever, so termination
    // never completes and the kernel-side chain shows up as
    // `!registered !matched inactive busy 2` zombies that pin the gun
    // interface for hours and block the next dext generation from
    // matching. The services themselves terminate through the provider
    // cascade (they are children of this service), which makes the
    // kernel send device-removed to every client (event system,
    // emulators) so they close cleanly.
    //
    // Devices created by ANOTHER interface of the same gun are left
    // alone (that instance may be forwarding into them right now, and
    // releases them in its own Stop); the slot's location binding is
    // dropped when the last interface detaches, so a re-attach of the
    // gun recreates its devices.
    uint32_t slot = ivars->slot;
    ivars->slot = kOmniEmuGunInvalidSlot;
    if (slot != kOmniEmuGunInvalidSlot) {
        OmniEmuGunRegistryDetach(slot, this);
    }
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
void OmniEmuGunRealDevice::decodeKeyboardReport(const uint8_t * report)
{
    uint32_t keyButtons = 0;
    uint8_t hat = kGunHatCentered;
    for (uint32_t i = 3; i < kGunKeyboardReportSize; i++) {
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
    if (ivars->keyboardReportCount < kGunKeyboardReportLogLimit) {
        ivars->keyboardReportCount++;
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: kbd[%u] bytes=%02x %02x %02x %02x %02x %02x %02x %02x hat=%u buttons=%#x",
            (unsigned)ivars->keyboardReportCount,
            (unsigned)report[0], (unsigned)report[1], (unsigned)report[2],
            (unsigned)report[3], (unsigned)report[4], (unsigned)report[5],
            (unsigned)report[6], (unsigned)report[7],
            (unsigned)hat, (unsigned)keyButtons);
    }
    ivars->keyButtons = keyButtons;
    ivars->hatValue = hat;
}

// Copies one input report into a DriverKit buffer and hands it to a
// virtual device. A missing device (creation failed) is skipped and
// counts as success. The caller must hold a reference on `device` for
// the duration of the call.
static kern_return_t
sendReport(OmniEmuGunHIDVirtualDevice * device, uint64_t timestamp, const uint8_t * report, size_t length)
{
    if (device == nullptr) {
        return kIOReturnSuccess;
    }
    IOBufferMemoryDescriptor * buffer = nullptr;
    kern_return_t ret = IOBufferMemoryDescriptor::Create(kIOMemoryDirectionOut, length, 0, &buffer);
    if (ret != kIOReturnSuccess) {
        return ret;
    }
    if (buffer == nullptr) {
        return kIOReturnNoMemory;
    }
    uint64_t bufferAddress = 0;
    uint64_t bufferLength = 0;
    ret = buffer->Map(0, 0, 0, 0, &bufferAddress, &bufferLength);
    if (ret == kIOReturnSuccess && (bufferAddress == 0 || bufferLength < length)) {
        ret = kIOReturnNoMemory;
    }
    if (ret == kIOReturnSuccess) {
        memcpy(reinterpret_cast<void *>(bufferAddress), report, length);
        ret = device->handleReport(timestamp, buffer, (uint32_t)length, kIOHIDReportTypeInput, 0);
    }
    OSSafeReleaseNULL(buffer);
    return ret;
}

// Builds the mouse and stick reports from the current state and sends
// them to the gun's virtual devices (mouse, stick, pad). Mouse buttons come from the mouse
// report; stick buttons B4...B7 and the d-pad bits come from the decoded
// keyboard state, so keys survive into the virtual devices even though
// the base-class dispatch never runs.
void OmniEmuGunRealDevice::forwardReports(uint64_t timestamp)
{
    uint8_t mouseReport[kOmniEmuGunVirtualMouseReportSize] = {
        kOmniEmuGunVirtualInputReportID,
        (uint8_t)(ivars->mouseButtons & 0x07),
        (uint8_t)(ivars->lastX & 0xFF),
        (uint8_t)(ivars->lastX >> 8),
        (uint8_t)(ivars->lastY & 0xFF),
        (uint8_t)(ivars->lastY >> 8),
    };
    uint8_t stickButtons = (uint8_t)((ivars->mouseButtons & 0x07) | ivars->keyButtons);
    // HID hat codes to the descriptor's DPadUp/Down/Right/Left bit order.
    uint8_t hat = ivars->hatValue & 0x0F;
    uint8_t dpadBits = 0;
    if (hat == 0 || hat == 1 || hat == 7) dpadBits |= 1 << 0;   // up
    if (hat == 3 || hat == 4 || hat == 5) dpadBits |= 1 << 1;   // down
    if (hat == 1 || hat == 2 || hat == 3) dpadBits |= 1 << 2;   // right
    if (hat == 5 || hat == 6 || hat == 7) dpadBits |= 1 << 3;   // left
    // Stick/pad aim goes through the slot's calibration (full 0..4095
    // across the screen); the mouse report above stays raw.
    // The calibration is copied out under the registry lock.
    OmniEmuGunCalibration calibration = OmniEmuGunCalibrationGet(ivars->slot);
    uint16_t aimX = calibration.valid ? OmniEmuGunCalibrateAxis(ivars->lastX, calibration.xMin, calibration.xMax) : (uint16_t)ivars->lastX;
    uint16_t aimY = calibration.valid ? OmniEmuGunCalibrateAxis(ivars->lastY, calibration.yMin, calibration.yMax) : (uint16_t)ivars->lastY;
    uint8_t stickReport[kOmniEmuGunVirtualStickReportSize] = {
        kOmniEmuGunVirtualInputReportID,
        (uint8_t)(aimX & 0xFF),
        (uint8_t)(aimX >> 8),
        (uint8_t)(aimY & 0xFF),
        (uint8_t)(aimY >> 8),
        (uint8_t)(ivars->stickRX & 0xFF),
        (uint8_t)((ivars->stickRX >> 8) & 0xFF),
        (uint8_t)(ivars->stickRY & 0xFF),
        (uint8_t)((ivars->stickRY >> 8) & 0xFF),
        stickButtons,
        dpadBits,
    };

    // The slot's devices are shared with the other interfaces of this
    // gun, which run on their own queues and may detach at any moment.
    // Take retained references under the registry lock, send unlocked,
    // then release: a concurrent Detach can then only drop the slot's
    // reference, never free a device in the middle of handleReport.
    OmniEmuGunSlotDevices devices;
    OmniEmuGunRegistryCopyDevices(ivars->slot, &devices);
    kern_return_t mouseRet = sendReport(devices.mouse, timestamp, mouseReport, sizeof(mouseReport));
    kern_return_t stickRet = sendReport(devices.stick, timestamp, stickReport, sizeof(stickReport));
    // The pad mirrors the stick byte for byte (same descriptor).
    kern_return_t padRet = sendReport(devices.pad, timestamp, stickReport, sizeof(stickReport));
    OmniEmuGunSlotDevicesRelease(&devices);

    if ((mouseRet != kIOReturnSuccess || stickRet != kIOReturnSuccess || padRet != kIOReturnSuccess) &&
        ivars->sendFailureCount < kGunSendFailureLogLimit) {
        ivars->sendFailureCount++;
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u forward failed [%u] (mouse %#x, stick %#x, pad %#x)",
            ivars->slot, (unsigned)ivars->sendFailureCount, mouseRet, stickRet, padRet);
    }
}

// Reads a raw report from the gun and forwards a normalized copy into
// both virtual devices of the gun's slot. Mouse (rid 1) and joystick
// (rid 3) reports share the layout; keyboard (rid 2) reports feed the
// stick's hat and upper button bits. The base-class handleReport is
// deliberately NOT called: no events ever reach the system event
// stream, so gun input cannot move the system cursor.
void OmniEmuGunRealDevice::handleReport(
    uint64_t timestamp,
    uint8_t * report,
    uint32_t reportLength,
    IOHIDReportType reportType,
    uint32_t reportID)
{
    if (reportType != kIOHIDReportTypeInput || ivars->slot == kOmniEmuGunInvalidSlot) {
        return;
    }
    if (reportLength < 1) {
        return;
    }

    uint8_t reportByte = report[0];
    if (reportByte == kGunKeyboardReportID) {
        // Keyboard report; boot layout needs at least 8 bytes.
        if (reportLength >= kGunKeyboardReportSize) {
            decodeKeyboardReport(report);
            forwardReports(timestamp);
        }
        return;
    }
    if (reportByte != kGunMouseReportID && reportByte != kGunJoystickReportID) {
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
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: first report (rid %u, buttons %#x, x %u, y %u)",
            (unsigned)reportByte, (unsigned)buttons, (unsigned)x, (unsigned)y);
    }
    if (ivars->rawReportCount < kGunRawReportLogLimit) {
        ivars->rawReportCount++;
        os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: raw[%u] rid=%u len=%u bytes=%02x %02x %02x %02x %02x %02x -> x=%u y=%u",
            (unsigned)ivars->rawReportCount, (unsigned)reportByte, (unsigned)reportLength,
            (unsigned)report[0], (unsigned)report[1], (unsigned)report[2],
            (unsigned)report[3], (unsigned)report[4], (unsigned)report[5],
            (unsigned)x, (unsigned)y);
    }

    // Normalize the raw aim onto the virtual axis range (0..4095). BOTH
    // axes are scaled by the same factor, 4095 / 1023
    // (kOmniEmuGunVirtualAxisMax / kOmniEmuGunPhysicalAxisMax); nothing is
    // clamped here.
    //
    // OPEN QUESTION: an earlier version of this comment said the gun
    // reports X in 0..1023 and Y in 0..767 and that each axis is scaled
    // "on its own maximum". The code never did that for Y: if Y really
    // tops out at 767, the forwarded Y only reaches ~3070 of 4095. Aim
    // (OmniEmu/MAME bounds, the stick calibration feature report) was
    // calibrated on hardware against exactly this arithmetic, so it must
    // not be changed without re-checking the gun's real Y range on the
    // cabinet and recalibrating.
    ivars->lastX = (uint32_t)(((uint64_t)x * kOmniEmuGunVirtualAxisMax) / kOmniEmuGunPhysicalAxisMax);
    ivars->lastY = (uint32_t)(((uint64_t)y * kOmniEmuGunVirtualAxisMax) / kOmniEmuGunPhysicalAxisMax);
    ivars->mouseButtons = buttons;

    // Spring-stick deflection for Rx/Ry: displacement from a center that
    // follows the aim at 1/16 per report (125 Hz, so ~128 ms to recenter).
    // First report seeds the center, so attach never slams the stick.
    if (!ivars->springCentered) {
        ivars->stickCenterX = (int32_t)ivars->lastX;
        ivars->stickCenterY = (int32_t)ivars->lastY;
        ivars->springCentered = true;
    }
    int32_t dx = (int32_t)ivars->lastX - ivars->stickCenterX;
    int32_t dy = (int32_t)ivars->lastY - ivars->stickCenterY;
    ivars->stickCenterX += dx / 16;
    ivars->stickCenterY += dy / 16;
    ivars->stickRX = (dx < -kOmniEmuGunStickDeflectionMax) ? -kOmniEmuGunStickDeflectionMax
        : (dx > kOmniEmuGunStickDeflectionMax ? kOmniEmuGunStickDeflectionMax : dx);
    ivars->stickRY = (dy < -kOmniEmuGunStickDeflectionMax) ? -kOmniEmuGunStickDeflectionMax
        : (dy > kOmniEmuGunStickDeflectionMax ? kOmniEmuGunStickDeflectionMax : dy);

    forwardReports(timestamp);
}
