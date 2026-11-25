#pragma once

#include <DriverKit/DriverKit.h>

// Device kind passed to the virtual device at creation.
enum MamerGunHIDDeviceKind : uint32_t
{
    MamerGunHIDKindMouse = 0,
    MamerGunHIDKindJoystick = 1,
};
