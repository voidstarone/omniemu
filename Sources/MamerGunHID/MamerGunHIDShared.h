#pragma once

#include <DriverKit/DriverKit.h>

// Device kind passed to the virtual device at creation.
enum MamerGunHIDDeviceKind : uint32_t
{
    MamerGunHIDKindMouse = 0,
    MamerGunHIDKindJoystick = 1,
    // Joystick twin that SDL treats as a Steam virtual gamepad: VID/PID
    // 0x045E/0x028E with product "GamePad-N" makes SDL pin the device to
    // player index N-1 (SDL_iokitjoystick.c GetSteamVirtualGamepadSlot).
    // Emulators that bind SDL devices by player index (PCSX2's "SDL-N")
    // then see each gun at a fixed index, independent of IOKit
    // enumeration order. Same report layout as the joystick.
    MamerGunHIDKindPad = 2,
};

// Number of device kinds above; sizes the per-slot device table.
static constexpr uint32_t kMamerGunHIDKindCount = 3;

// SDL player index of gun slot 1's pad is kMamerGunPadFirstGamePadNumber - 1;
// slot N uses number + N - 1. High numbers keep the guns clear of the
// low indexes real controllers take. Mamer's SDL bindings depend on
// these values (GunSDLIdentity.padPlayerIndex) - change both together.
static constexpr uint32_t kMamerGunPadFirstGamePadNumber = 9;

// --- Physical guns -------------------------------------------------------

// USB product IDs of the two RetroShooter guns (VID 0x0483). Must match
// the ProductID keys of the MamerGunRealDevice personalities in
// Info.plist (22352 / 22353 decimal there).
static constexpr uint32_t kMamerGunPhysicalProductIDGun1 = 0x5750;
static constexpr uint32_t kMamerGunPhysicalProductIDGun2 = 0x5751;

// Divisor the real device uses to normalize BOTH raw gun axes onto the
// virtual axis range (see MamerGunRealDevice::handleReport).
static constexpr uint32_t kMamerGunPhysicalAxisMax = 1023;

// --- Slots ---------------------------------------------------------------

// Two gun slots, fixed. Slot numbers are 1-based (1...kMamerGunSlotCount);
// kMamerGunInvalidSlot means "no slot" (registry full, or lock missing).
static constexpr uint32_t kMamerGunSlotCount = 2;
static constexpr uint32_t kMamerGunInvalidSlot = 0;

// --- Virtual devices -----------------------------------------------------

// Identity of the virtual mouse / stick: VID 0x0483, PID base + slot
// (0x6001/0x6002 mouse, 0x6011/0x6012 stick), LocationID base + slot.
// The swallow personalities in Info.plist and Mamer's GunModel match
// these exact values.
static constexpr uint32_t kMamerGunVirtualVendorID = 0x0483;
static constexpr uint32_t kMamerGunVirtualMouseProductIDBase = 0x6000;
static constexpr uint32_t kMamerGunVirtualStickProductIDBase = 0x6010;
static constexpr uint32_t kMamerGunVirtualLocationIDBase = 0x04830000;

// Identity of the virtual pad: the Xbox 360 wired VID/PID (the only one
// SDL honors "GamePad-N" for), its own LocationID base + slot, and a
// nonzero version number (see newDeviceDescription).
static constexpr uint32_t kMamerGunPadVendorID = 0x045E;
static constexpr uint32_t kMamerGunPadProductID = 0x028E;
static constexpr uint32_t kMamerGunPadLocationIDBase = 0x04830010;
static constexpr uint32_t kMamerGunPadVersionNumber = 0x0200;

// Logical maximum of the virtual X/Y axes (0..4095) and of the stick's
// spring deflection Rx/Ry (-4095..4095). The report descriptors in
// MamerGunHIDVirtualDevice.cpp encode the same values as raw bytes.
static constexpr uint32_t kMamerGunVirtualAxisMax = 4095;
static constexpr int32_t kMamerGunStickDeflectionMax = 4095;

// Input report ID of every virtual device (mouse, stick and pad), and
// the input report sizes including that ID byte.
static constexpr uint8_t kMamerGunVirtualInputReportID = 1;
static constexpr uint32_t kMamerGunVirtualMouseReportSize = 6;
static constexpr uint32_t kMamerGunVirtualStickReportSize = 11;

class MamerGunHIDVirtualDevice;

// --- Aim calibration -----------------------------------------------------

// Per-slot aim calibration, in virtual axis units (0..4095): the raw
// span one gun covers when aimed edge to edge. The camera sees more than
// the screen, so raw aim never reaches all four edges; the stick and pad
// rescale X/Y through these bounds so every emulator gets full-range
// aim. The mouse stays raw (MAME and Mamer calibrate it themselves).
// Sent by Mamer as feature report kMamerGunCalibrationReportID on the
// slot's stick; kept per slot number so it survives replugs.
static constexpr uint8_t kMamerGunCalibrationReportID = 2;

// Calibration feature report payload: xMin, xMax, yMin, yMax as u16
// little-endian (8 bytes), optionally preceded by the report ID byte (9).
// Mamer's GunAimCorrectionSync builds the same layout.
static constexpr uint64_t kMamerGunCalibrationPayloadSize = 8;
static constexpr uint64_t kMamerGunCalibrationReportSizeWithID = 9;

struct MamerGunCalibration
{
    bool valid = false;
    uint16_t xMin = 0;
    uint16_t xMax = kMamerGunVirtualAxisMax;
    uint16_t yMin = 0;
    uint16_t yMax = kMamerGunVirtualAxisMax;
};

// Both take the registry lock internally and copy the value in or out;
// safe from any dispatch queue.
void MamerGunCalibrationSet(uint32_t slot, const MamerGunCalibration & calibration);
MamerGunCalibration MamerGunCalibrationGet(uint32_t slot);

// Maps a raw axis value through [min, max] onto 0..4095, clamped.
static inline uint16_t MamerGunCalibrateAxis(uint32_t raw, uint16_t min, uint16_t max)
{
    if (max <= min) {
        return (uint16_t)(raw > kMamerGunVirtualAxisMax ? kMamerGunVirtualAxisMax : raw);
    }
    if (raw <= min) {
        return 0;
    }
    if (raw >= max) {
        return (uint16_t)kMamerGunVirtualAxisMax;
    }
    return (uint16_t)(((raw - min) * kMamerGunVirtualAxisMax) / (uint32_t)(max - min));
}

// --- Gun registry (defined in MamerGunHIDRoot.cpp) -----------------------
//
// Process-wide table of gun slots, shared by every MamerGunRealDevice
// instance (one per IOHIDInterface of a gun; all interfaces of one
// physical gun share a slot by USB location ID). Every function takes
// the registry lock internally and never calls out of the dext while
// holding it, so they are safe from any service's dispatch queue.
//
// Ownership scheme:
//  - A slot is bound to a location while its user count is nonzero.
//    Attach increments the count, Detach decrements it; the binding is
//    dropped only when the last user detaches.
//  - Each virtual device in a slot is owned by the instance that created
//    it (its IOKit provider). The slot holds the +1 reference from
//    Create(). Only the creator's Detach removes and releases it, so a
//    stale or sibling instance stopping can never release devices that
//    belong to another (possibly newer) instance.
//  - Report forwarding never uses the slot's pointers directly: it calls
//    CopyDevices, which retains each device under the lock; the caller
//    uses them unlocked and releases them afterwards. A concurrent
//    Detach then only drops the slot's reference, and the object stays
//    alive until the in-flight forward releases its own.

// The virtual devices of one slot, each retained for the caller (or
// nullptr). Release them with MamerGunSlotDevicesRelease.
struct MamerGunSlotDevices
{
    MamerGunHIDVirtualDevice * mouse = nullptr;
    MamerGunHIDVirtualDevice * stick = nullptr;
    MamerGunHIDVirtualDevice * pad = nullptr;
};

// Makes sure the registry lock exists. Returns false when it cannot be
// allocated; every other registry function then fails closed.
bool MamerGunRegistryPrepare();

// Binds `locationID` to a slot (reusing the slot already bound to that
// location) and adds one user. Returns the 1-based slot number, or
// kMamerGunInvalidSlot when every slot belongs to another location.
// Each successful Attach must be balanced by exactly one Detach.
uint32_t MamerGunRegistryAttach(uint64_t locationID, uint32_t productID);

// Removes one user of `slot`. Devices created by `owner` are taken out
// of the slot and released (outside the lock); the location binding is
// dropped when the last user leaves.
void MamerGunRegistryDetach(uint32_t slot, const void * owner);

// Reserves creation of the slot's `kind` device for `owner`. Returns
// true when the caller must now Create() the device and report the
// outcome with MamerGunRegistryInstallDevice; false when the device
// already exists or another instance is creating it.
bool MamerGunRegistryClaimDevice(uint32_t slot, uint32_t kind, const void * owner);

// Completes a claim. `device` is the +1 reference from Create() (the
// slot takes it over) or nullptr when creation failed (claim dropped).
// DRIVERKIT_CONSUMED: the reference is always consumed, even on failure.
void MamerGunRegistryInstallDevice(uint32_t slot, uint32_t kind, const void * owner, DRIVERKIT_CONSUMED MamerGunHIDVirtualDevice * device);

// True when the slot's `kind` device exists or is being created by
// another instance right now.
bool MamerGunRegistryHasDevice(uint32_t slot, uint32_t kind);

// Copies the slot's devices into `devices`, each retained under the
// lock. Always pair with MamerGunSlotDevicesRelease.
void MamerGunRegistryCopyDevices(uint32_t slot, MamerGunSlotDevices * devices);
void MamerGunSlotDevicesRelease(MamerGunSlotDevices * devices);
