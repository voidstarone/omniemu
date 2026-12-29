#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "OmniEmuGunHIDShared.h"
#include "OmniEmuGunHIDVirtualDevice.h"
#include "OmniEmuGunRealDevice.h"

// The descriptor bytes below encode the report ID
// (kOmniEmuGunVirtualInputReportID), the axis range
// (kOmniEmuGunVirtualAxisMax, 0xFF 0x0F) and the calibration feature
// report ID (kOmniEmuGunCalibrationReportID) literally; keep them in step
// with OmniEmuGunHIDShared.h.
//
// Absolute mouse, report ID 1, 6-byte input report:
// [01, buttons(3) | pad(5), Xlo, Xhi, Ylo, Yhi], axes 0..4095.
static const uint8_t kMouseDescriptor[] = {
    0x05, 0x01,                    // Usage Page (Generic Desktop)
    0x09, 0x02,                    // Usage (Mouse)
    0xA1, 0x01,                    // Collection (Application)
    0x85, 0x01,                    //   Report ID (1)
    0x09, 0x01,                    //   Usage (Pointer)
    0xA1, 0x00,                    //   Collection (Physical)
    0x05, 0x09,                    //     Usage Page (Button)
    0x19, 0x01,                    //     Usage Minimum (1)
    0x29, 0x03,                    //     Usage Maximum (3)
    0x15, 0x00,                    //     Logical Minimum (0)
    0x25, 0x01,                    //     Logical Maximum (1)
    0x95, 0x03,                    //     Report Count (3)
    0x75, 0x01,                    //     Report Size (1)
    0x81, 0x02,                    //     Input (Data,Var,Abs)
    0x95, 0x01, 0x75, 0x05, 0x81, 0x03,   // 5-bit padding
    0x05, 0x01,                    //     Usage Page (Generic Desktop)
    0x09, 0x30,                    //     Usage (X)
    0x09, 0x31,                    //     Usage (Y)
    0x15, 0x00,                    //     Logical Minimum (0)
    0x26, 0xFF, 0x0F,              //     Logical Maximum (4095)
    0x75, 0x10,                    //     Report Size (16)
    0x95, 0x02,                    //     Report Count (2)
    0x81, 0x02,                    //     Input (Data,Var,Abs)
    0xC0,                          //   End Collection
    0xC0                           // End Collection
};

// Joystick, report ID 1, 11-byte input report:
// [01, X(2), Y(2), RX(2), RY(2), buttons(8), dpad(4) | pad(4)]
// X/Y absolute aim 0..4095. RX/RY absolute -4095..4095: center-sprung
// stick deflection for emulators that only know analog sticks (the dext
// tracks a spring center that follows the aim, so holding still centers
// the stick). Buttons 1..8 = mouse B1..B3 + keyboard B4..B7. The d-pad
// is four BUTTONS with the standard Generic Desktop DPad usages: SDL
// ignores HID hat switches on these virtual devices, but maps these
// usages to buttons, so emulators finally see the keyboard d-pad.
static const uint8_t kJoystickDescriptor[] = {
    0x05, 0x01,                    // Usage Page (Generic Desktop)
    0x09, 0x04,                    // Usage (Joystick)
    0xA1, 0x01,                    // Collection (Application)
    0x85, 0x01,                    //   Report ID (1)
    0x09, 0x01,                    //   Usage (Pointer)
    0xA1, 0x00,                    //   Collection (Physical)
    0x09, 0x30, 0x09, 0x31,        //   X, Y
    0x15, 0x00,                    //     Logical Minimum (0)
    0x26, 0xFF, 0x0F,              //     Logical Maximum (4095)
    0x75, 0x10, 0x95, 0x02, 0x81, 0x02,   // X,Y 16-bit Abs
    0x09, 0x33, 0x09, 0x34,        //   Rx, Ry (spring deflection)
    0x16, 0x01, 0xF0,              //     Logical Minimum (-4095)
    0x26, 0xFF, 0x0F,              //     Logical Maximum (4095)
    0x75, 0x10, 0x95, 0x02, 0x81, 0x02,   // Rx,Ry 16-bit Abs
    0x05, 0x09,                    //   Usage Page (Button)
    0x19, 0x01, 0x29, 0x08,        //   Buttons 1..8
    0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x08, 0x81, 0x02,   // 8 buttons
    0x05, 0x01,                    //   Usage Page (Generic Desktop)
    0x09, 0x90,                    //   Usage (DPadUp)
    0x09, 0x91,                    //   Usage (DPadDown)
    0x09, 0x92,                    //   Usage (DPadRight)
    0x09, 0x93,                    //   Usage (DPadLeft)
    0x75, 0x01, 0x95, 0x04, 0x81, 0x02,   // 4 dpad buttons
    0x75, 0x04, 0x95, 0x01, 0x81, 0x03,   // 4-bit padding
    0xC0,                          //   End Collection
    // Feature report 2 (vendor): aim calibration from OmniEmu,
    // [02, xMin(2), xMax(2), yMin(2), yMax(2)] little-endian. SDL and
    // emulators ignore vendor feature items.
    0x85, 0x02,                    //   Report ID (2)
    0x06, 0x00, 0xFF,              //   Usage Page (Vendor 0xFF00)
    0x09, 0x01,                    //   Usage (1)
    0x15, 0x00,                    //   Logical Minimum (0)
    0x27, 0xFF, 0xFF, 0x00, 0x00,  //   Logical Maximum (65535)
    0x75, 0x10, 0x95, 0x04,        //   4 x 16-bit
    0xB1, 0x02,                    //   Feature (Data,Var,Abs)
    0xC0                           // End Collection
};

struct OmniEmuGunHIDVirtualDevice_IVars
{
    uint32_t slot = 0;
    uint32_t kind = 0;
};

bool OmniEmuGunHIDVirtualDevice::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(OmniEmuGunHIDVirtualDevice_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void OmniEmuGunHIDVirtualDevice::free()
{
    IOSafeDeleteNULL(ivars, OmniEmuGunHIDVirtualDevice_IVars, 1);
    super::free();
}

bool OmniEmuGunHIDVirtualDevice::configure(uint32_t slot, uint32_t kind)
{
    ivars->slot = slot;
    ivars->kind = kind;
    return true;
}

bool OmniEmuGunHIDVirtualDevice::handleStart(IOService * provider)
{
    bool ok = super::handleStart(provider);
    if (!ok) {
        return false;
    }
    // The provider is the OmniEmuGunRealDevice that created us. It staged
    // our slot/kind just before Create(), so the kernel reads the right
    // description in this very start.
    OmniEmuGunRealDevice * parent = OSDynamicCast(OmniEmuGunRealDevice, provider);
    if (parent != nullptr) {
        configure(parent->pendingSlot(), parent->pendingKind());
    }
    os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: virtual device started (slot %u, kind %u)", ivars->slot, ivars->kind);
    return true;
}

// Appends `value` in decimal to the NUL-terminated `buffer` (DriverKit
// has no snprintf). Truncates silently if the buffer is too small.
static void appendDecimal(char * buffer, size_t capacity, uint32_t value)
{
    char digits[10];
    size_t count = 0;
    do {
        digits[count++] = (char)('0' + value % 10);
        value /= 10;
    } while (value != 0 && count < sizeof(digits));
    size_t length = strlen(buffer);
    while (count > 0 && length + 1 < capacity) {
        buffer[length++] = digits[--count];
    }
    buffer[length] = '\0';
}

// Adds a 32-bit number / a string under `key`. The dictionary retains
// the value, so the creation reference is dropped right away. A failed
// allocation leaves the key unset, as before.
static void setNumber(OSDictionary * dictionary, const char * key, uint64_t value)
{
    OSNumber * number = OSNumber::withNumber(value, 32);
    if (number != nullptr) {
        dictionary->setObject(key, number);
    }
    OSSafeReleaseNULL(number);
}

static void setString(OSDictionary * dictionary, const char * key, const char * value)
{
    OSString * string = OSString::withCString(value);
    if (string != nullptr) {
        dictionary->setObject(key, string);
    }
    OSSafeReleaseNULL(string);
}

// HID usages published for the virtual devices (Generic Desktop page).
static constexpr uint64_t kUsagePageGenericDesktop = 1;
static constexpr uint64_t kUsageMouse = 2;
static constexpr uint64_t kUsageJoystick = 4;
// Report interval in microseconds: 125 Hz.
static constexpr uint64_t kReportIntervalMicroseconds = 8000;

OSDictionary * OmniEmuGunHIDVirtualDevice::newDeviceDescription()
{
    uint32_t slot = ivars->slot;
    bool isMouse = (ivars->kind == OmniEmuGunHIDKindMouse);
    bool isPad = (ivars->kind == OmniEmuGunHIDKindPad);
    // The pad borrows the Xbox 360 wired VID/PID: SDL only honors the
    // "GamePad-N" player slot for that identity (see OmniEmuGunHIDShared.h).
    uint32_t vendorID = isPad ? kOmniEmuGunPadVendorID : kOmniEmuGunVirtualVendorID;
    uint32_t productID = isPad ? kOmniEmuGunPadProductID
        : (isMouse ? (kOmniEmuGunVirtualMouseProductIDBase + slot) : (kOmniEmuGunVirtualStickProductIDBase + slot));
    // Mouse and joystick of one gun share a LocationID so OmniEmu's
    // composite-interface dedupe treats them as one physical gun. The pad
    // gets its own (0x0483001N): it is not part of the gun's composite,
    // and the swallow personality matches it by this exact value so a
    // real Xbox 360 controller is never swallowed.
    uint32_t locationID = isPad ? (kOmniEmuGunPadLocationIDBase + slot) : (kOmniEmuGunVirtualLocationIDBase + slot);

    OSDictionary * description = OSDictionary::withCapacity(16);
    if (description == nullptr) {
        return nullptr;
    }

    uint64_t primaryUsage = isMouse ? kUsageMouse : kUsageJoystick;

    setNumber(description, kIOHIDVendorIDKey, vendorID);
    setNumber(description, kIOHIDProductIDKey, productID);
    setNumber(description, kIOHIDLocationIDKey, locationID);
    setString(description, kIOHIDManufacturerKey, "OmniEmu");

    // Pad product strings are exactly "GamePad-<n>": SDL parses that
    // number into the player index (n - 1).
    char padName[24] = "GamePad-";
    appendDecimal(padName, sizeof(padName), kOmniEmuGunPadFirstGamePadNumber + slot - 1);
    const char * productName = isPad ? padName : ((slot == 1)
        ? (isMouse ? "OmniEmu Gun 1 Mouse" : "OmniEmu Gun 1 Stick")
        : (isMouse ? "OmniEmu Gun 2 Mouse" : "OmniEmu Gun 2 Stick"));
    setString(description, kIOHIDProductKey, productName);

    const char * serial = (slot == 1)
        ? (isMouse ? "OmniEmuGun1Mouse" : (isPad ? "OmniEmuGun1Pad" : "OmniEmuGun1Stick"))
        : (isMouse ? "OmniEmuGun2Mouse" : (isPad ? "OmniEmuGun2Pad" : "OmniEmuGun2Stick"));
    setString(description, kIOHIDSerialNumberKey, serial);

    // Pad only: pins the version SDL embeds in its GUID (0x0200, what
    // IOKit already reports for the sticks). It must stay nonzero: SDL
    // treats 045E:028E version 0 as Valve's own Steam virtual gamepad
    // and routes it differently. Mouse/stick keep the implicit value so
    // their existing GUIDs (DuckStation bindings) do not move.
    if (isPad) {
        setNumber(description, kIOHIDVersionNumberKey, kOmniEmuGunPadVersionNumber);
    }

    // Pad only: kIOHIDVirtualHIDevice ("HIDVirtualDevice") = true. SDL's
    // MFi backend asks GameController.framework about every 045E:028E
    // device, claims it, then drops it (probed with PCSX2's SDL 3.4.20:
    // pads invisible). SDL skips MFi for devices carrying this flag, and
    // its HIDAPI Xbox 360 driver then defers too, leaving the pad to the
    // IOKit backend - the only one that honors the "GamePad-N" slot.
    if (isPad) {
        description->setObject("HIDVirtualDevice", kOSBooleanTrue);
    }

    setString(description, kIOHIDTransportKey, "Virtual");
    setNumber(description, kIOHIDPrimaryUsagePageKey, kUsagePageGenericDesktop);
    setNumber(description, kIOHIDPrimaryUsageKey, primaryUsage);

    OSArray * pairs = OSArray::withCapacity(2);
    if (pairs != nullptr) {
        OSNumber * number = OSNumber::withNumber(kUsagePageGenericDesktop, 32);
        if (number != nullptr) {
            pairs->setObject(number);
        }
        OSSafeReleaseNULL(number);
        number = OSNumber::withNumber(primaryUsage, 32);
        if (number != nullptr) {
            pairs->setObject(number);
        }
        OSSafeReleaseNULL(number);
        description->setObject(kIOHIDDeviceUsagePairsKey, pairs);
    }
    OSSafeReleaseNULL(pairs);

    setNumber(description, kIOHIDReportIntervalKey, kReportIntervalMicroseconds);

    // RegisterService from IOHIDDevice::start, never from handleStart.
    description->setObject("RegisterService", kOSBooleanTrue);

    return description;
}

OSData * OmniEmuGunHIDVirtualDevice::newReportDescriptor()
{
    if (ivars->kind == OmniEmuGunHIDKindMouse) {
        return OSData::withBytes(kMouseDescriptor, sizeof(kMouseDescriptor));
    }
    return OSData::withBytes(kJoystickDescriptor, sizeof(kJoystickDescriptor));
}

// Receives OmniEmu's calibration feature report on a stick or pad and
// stores it for the slot. Other reports are accepted and ignored: the
// request always completes with success, and the completed length is 0
// unless a calibration payload was consumed.
kern_return_t OmniEmuGunHIDVirtualDevice::setReport(IOMemoryDescriptor * report,
                                                  IOHIDReportType reportType,
                                                  IOOptionBits options,
                                                  uint32_t completionTimeout,
                                                  OSAction * action)
{
    uint32_t length = 0;
    if (report != nullptr && reportType == kIOHIDReportTypeFeature &&
        (options & 0xFF) == kOmniEmuGunCalibrationReportID && ivars->kind != OmniEmuGunHIDKindMouse) {
        uint64_t reportLength = 0;
        kern_return_t ret = report->GetLength(&reportLength);
        if (ret != kIOReturnSuccess) {
            os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u calibration report GetLength failed (%#x)", ivars->slot, ret);
            reportLength = 0;
        }
        IOMemoryMap * map = nullptr;
        if (reportLength > 0) {
            ret = report->CreateMapping(0, 0, 0, 0, 0, &map);
            if (ret != kIOReturnSuccess || map == nullptr) {
                os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u calibration report mapping failed (%#x)", ivars->slot, ret);
            }
        }
        if (map != nullptr) {
            const uint8_t * bytes = reinterpret_cast<const uint8_t *>(map->GetAddress());
            // Never read past the report or the mapping, whichever is
            // shorter.
            uint64_t available = map->GetLength();
            if (available > reportLength) {
                available = reportLength;
            }
            if (bytes == nullptr) {
                available = 0;
            }
            // Accept the payload with or without the leading report ID.
            uint64_t offset = (available >= kOmniEmuGunCalibrationReportSizeWithID &&
                bytes[0] == kOmniEmuGunCalibrationReportID) ? 1 : 0;
            if (available >= offset + kOmniEmuGunCalibrationPayloadSize) {
                const uint8_t * p = bytes + offset;
                OmniEmuGunCalibration calibration;
                calibration.xMin = (uint16_t)(p[0] | (p[1] << 8));
                calibration.xMax = (uint16_t)(p[2] | (p[3] << 8));
                calibration.yMin = (uint16_t)(p[4] | (p[5] << 8));
                calibration.yMax = (uint16_t)(p[6] | (p[7] << 8));
                calibration.valid = calibration.xMax > calibration.xMin && calibration.yMax > calibration.yMin;
                // Stored under the registry lock; the mapping is only
                // read here, on this device's queue.
                OmniEmuGunCalibrationSet(ivars->slot, calibration);
                length = (uint32_t)(offset + kOmniEmuGunCalibrationPayloadSize);
            } else {
                os_log(OS_LOG_DEFAULT, "OmniEmuGunHID: slot %u calibration report too short (%llu bytes); ignored",
                    ivars->slot, available);
            }
            OSSafeReleaseNULL(map);
        }
    }
    if (action != nullptr) {
        CompleteReport(action, kIOReturnSuccess, length);
    }
    return kIOReturnSuccess;
}
