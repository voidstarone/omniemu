#include <os/log.h>

#include <DriverKit/DriverKit.h>
#include <HIDDriverKit/HIDDriverKit.h>

#include "MamerGunHIDShared.h"
#include "MamerGunHIDVirtualDevice.h"
#include "MamerGunRealDevice.h"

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

// Joystick, report ID 1, 7-byte input report:
// [01, Xlo, Xhi, Ylo, Yhi, buttons(8), hat(4) | pad(4)], axes 0..4095,
// hat null state 0xF = centered.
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
    0x05, 0x09,                    //     Usage Page (Button)
    0x19, 0x01, 0x29, 0x08,        //   Buttons 1..8
    0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x08, 0x81, 0x02,   // 8 buttons
    0x09, 0x39,                    //     Usage (Hat switch)
    0x15, 0x00, 0x25, 0x07,
    0x35, 0x00, 0x46, 0x3B, 0x01,  // Physical Min 0 / Max 315
    0x65, 0x14,                    //     Unit (degrees)
    0x75, 0x04, 0x95, 0x01, 0x81, 0x42,   // Hat 4-bit, null state (0xF)
    0x65, 0x00,
    0x75, 0x04, 0x95, 0x01, 0x81, 0x03,   // 4-bit padding
    0xC0,                          //   End Collection
    0xC0                           // End Collection
};

struct MamerGunHIDVirtualDevice_IVars
{
    uint32_t slot = 0;
    uint32_t kind = 0;
};

bool MamerGunHIDVirtualDevice::init()
{
    if (!super::init()) {
        return false;
    }
    ivars = IONewZero(MamerGunHIDVirtualDevice_IVars, 1);
    if (ivars == nullptr) {
        return false;
    }
    return true;
}

void MamerGunHIDVirtualDevice::free()
{
    IOSafeDeleteNULL(ivars, MamerGunHIDVirtualDevice_IVars, 1);
    super::free();
}

bool MamerGunHIDVirtualDevice::configure(uint32_t slot, uint32_t kind)
{
    ivars->slot = slot;
    ivars->kind = kind;
    return true;
}

bool MamerGunHIDVirtualDevice::handleStart(IOService * provider)
{
    bool ok = super::handleStart(provider);
    if (!ok) {
        return false;
    }
    // The provider is the MamerGunRealDevice that created us. It staged
    // our slot/kind just before Create(), so the kernel reads the right
    // description in this very start.
    MamerGunRealDevice * parent = OSDynamicCast(MamerGunRealDevice, provider);
    if (parent != nullptr) {
        configure(parent->pendingSlot(), parent->pendingKind());
    }
    os_log(OS_LOG_DEFAULT, "MamerGunHID: virtual device started (slot %u, kind %u)", ivars->slot, ivars->kind);
    return true;
}

OSDictionary * MamerGunHIDVirtualDevice::newDeviceDescription()
{
    uint32_t slot = ivars->slot;
    bool isMouse = (ivars->kind == MamerGunHIDKindMouse);
    uint32_t productID = isMouse ? (0x6000 + slot) : (0x6010 + slot);
    // Mouse and joystick of one gun share a LocationID so Mamer's
    // composite-interface dedupe treats them as one physical gun.
    uint32_t locationID = 0x04830000 + slot;

    OSDictionary * description = OSDictionary::withCapacity(16);
    if (description == nullptr) {
        return nullptr;
    }

    OSNumber * number = nullptr;
    OSString * string = nullptr;
    OSArray * pairs = nullptr;

    number = OSNumber::withNumber((uint64_t)0x0483, 32);
    if (number) description->setObject(kIOHIDVendorIDKey, number);
    OSSafeReleaseNULL(number);

    number = OSNumber::withNumber((uint64_t)productID, 32);
    if (number) description->setObject(kIOHIDProductIDKey, number);
    OSSafeReleaseNULL(number);

    number = OSNumber::withNumber((uint64_t)locationID, 32);
    if (number) description->setObject(kIOHIDLocationIDKey, number);
    OSSafeReleaseNULL(number);

    string = OSString::withCString("Mamer");
    if (string) description->setObject(kIOHIDManufacturerKey, string);
    OSSafeReleaseNULL(string);

    const char * productName = (slot == 1)
        ? (isMouse ? "Mamer Gun 1 Mouse" : "Mamer Gun 1 Stick")
        : (isMouse ? "Mamer Gun 2 Mouse" : "Mamer Gun 2 Stick");
    string = OSString::withCString(productName);
    if (string) description->setObject(kIOHIDProductKey, string);
    OSSafeReleaseNULL(string);

    const char * serial = (slot == 1)
        ? (isMouse ? "MamerGun1Mouse" : "MamerGun1Stick")
        : (isMouse ? "MamerGun2Mouse" : "MamerGun2Stick");
    string = OSString::withCString(serial);
    if (string) description->setObject(kIOHIDSerialNumberKey, string);
    OSSafeReleaseNULL(string);

    string = OSString::withCString("Virtual");
    if (string) description->setObject(kIOHIDTransportKey, string);
    OSSafeReleaseNULL(string);

    number = OSNumber::withNumber((uint64_t)1, 32); // Generic Desktop
    if (number) description->setObject(kIOHIDPrimaryUsagePageKey, number);
    OSSafeReleaseNULL(number);

    number = OSNumber::withNumber((uint64_t)(isMouse ? 2 : 4), 32); // Mouse / Joystick
    if (number) description->setObject(kIOHIDPrimaryUsageKey, number);
    OSSafeReleaseNULL(number);

    pairs = OSArray::withCapacity(2);
    if (pairs) {
        number = OSNumber::withNumber((uint64_t)1, 32);
        if (number) pairs->setObject(number);
        OSSafeReleaseNULL(number);
        number = OSNumber::withNumber((uint64_t)(isMouse ? 2 : 4), 32);
        if (number) pairs->setObject(number);
        OSSafeReleaseNULL(number);
        description->setObject(kIOHIDDeviceUsagePairsKey, pairs);
    }
    OSSafeReleaseNULL(pairs);

    number = OSNumber::withNumber((uint64_t)8000, 32); // 125 Hz
    if (number) description->setObject(kIOHIDReportIntervalKey, number);
    OSSafeReleaseNULL(number);

    // RegisterService from IOHIDDevice::start, never from handleStart.
    description->setObject("RegisterService", kOSBooleanTrue);

    return description;
}

OSData * MamerGunHIDVirtualDevice::newReportDescriptor()
{
    if (ivars->kind == MamerGunHIDKindMouse) {
        return OSData::withBytes(kMouseDescriptor, sizeof(kMouseDescriptor));
    }
    return OSData::withBytes(kJoystickDescriptor, sizeof(kJoystickDescriptor));
}
