#pragma once

#include <DriverKit/DriverKit.h>

// Device kind passed to the virtual device at creation.
enum OmniEmuGunHIDDeviceKind : uint32_t
{
    OmniEmuGunHIDKindMouse = 0,
    OmniEmuGunHIDKindJoystick = 1,
    // Joystick twin that SDL treats as a Steam virtual gamepad: VID/PID
    // 0x045E/0x028E with product "GamePad-N" makes SDL pin the device to
    // player index N-1 (SDL_iokitjoystick.c GetSteamVirtualGamepadSlot).
    // Emulators that bind SDL devices by player index (PCSX2's "SDL-N")
    // then see each gun at a fixed index, independent of IOKit
    // enumeration order. Same report layout as the joystick.
    OmniEmuGunHIDKindPad = 2,
};

// Number of device kinds above; sizes the per-slot device table.
static constexpr uint32_t kOmniEmuGunHIDKindCount = 3;

// SDL player index of gun slot 1's pad is kOmniEmuGunPadFirstGamePadNumber - 1;
// slot N uses number + N - 1. High numbers keep the guns clear of the
// low indexes real controllers take. OmniEmu's SDL bindings depend on
// these values (GunSDLIdentity.padPlayerIndex) - change both together.
static constexpr uint32_t kOmniEmuGunPadFirstGamePadNumber = 9;

// --- Physical guns -------------------------------------------------------

// USB product IDs of the two RetroShooter guns (VID 0x0483). Must match
// the ProductID keys of the OmniEmuGunRealDevice personalities in
// Info.plist (22352 / 22353 decimal there).
static constexpr uint32_t kOmniEmuGunPhysicalProductIDGun1 = 0x5750;
static constexpr uint32_t kOmniEmuGunPhysicalProductIDGun2 = 0x5751;

// Divisor the real device uses to normalize BOTH raw gun axes onto the
// virtual axis range (see OmniEmuGunRealDevice::handleReport).
static constexpr uint32_t kOmniEmuGunPhysicalAxisMax = 1023;

// --- Slots ---------------------------------------------------------------

// Two gun slots, fixed. Slot numbers are 1-based (1...kOmniEmuGunSlotCount);
// kOmniEmuGunInvalidSlot means "no slot" (registry full, or lock missing).
static constexpr uint32_t kOmniEmuGunSlotCount = 2;
static constexpr uint32_t kOmniEmuGunInvalidSlot = 0;

// --- Virtual devices -----------------------------------------------------

// Identity of the virtual mouse / stick: VID 0x0483, PID base + slot
// (0x6001/0x6002 mouse, 0x6011/0x6012 stick), LocationID base + slot.
// The swallow personalities in Info.plist and OmniEmu's GunModel match
// these exact values.
static constexpr uint32_t kOmniEmuGunVirtualVendorID = 0x0483;
static constexpr uint32_t kOmniEmuGunVirtualMouseProductIDBase = 0x6000;
static constexpr uint32_t kOmniEmuGunVirtualStickProductIDBase = 0x6010;
static constexpr uint32_t kOmniEmuGunVirtualLocationIDBase = 0x04830000;

// Identity of the virtual pad: the Xbox 360 wired VID/PID (the only one
// SDL honors "GamePad-N" for), its own LocationID base + slot, and a
// nonzero version number (see newDeviceDescription).
static constexpr uint32_t kOmniEmuGunPadVendorID = 0x045E;
static constexpr uint32_t kOmniEmuGunPadProductID = 0x028E;
static constexpr uint32_t kOmniEmuGunPadLocationIDBase = 0x04830010;
static constexpr uint32_t kOmniEmuGunPadVersionNumber = 0x0200;

// Logical maximum of the virtual X/Y axes (0..4095) and of the stick's
// spring deflection Rx/Ry (-4095..4095). The report descriptors in
// OmniEmuGunHIDVirtualDevice.cpp encode the same values as raw bytes.
static constexpr uint32_t kOmniEmuGunVirtualAxisMax = 4095;
static constexpr int32_t kOmniEmuGunStickDeflectionMax = 4095;

// Input report ID of every virtual device (mouse, stick and pad), and
// the input report sizes including that ID byte.
static constexpr uint8_t kOmniEmuGunVirtualInputReportID = 1;
static constexpr uint32_t kOmniEmuGunVirtualMouseReportSize = 6;
static constexpr uint32_t kOmniEmuGunVirtualStickReportSize = 11;

class OmniEmuGunHIDVirtualDevice;

// --- Aim calibration -----------------------------------------------------

// Per-slot aim calibration, in virtual axis units (0..4095): the raw
// span one gun covers when aimed edge to edge. The camera sees more than
// the screen, so raw aim never reaches all four edges; the stick and pad
// rescale X/Y through these bounds so every emulator gets full-range
// aim. The mouse stays raw (MAME and OmniEmu calibrate it themselves).
// Sent by OmniEmu as feature report kOmniEmuGunCalibrationReportID on the
// slot's stick; kept per slot number so it survives replugs.
static constexpr uint8_t kOmniEmuGunCalibrationReportID = 2;

// Calibration feature report payload: xMin, xMax, yMin, yMax as u16
// little-endian (8 bytes), optionally preceded by the report ID byte (9).
// OmniEmu's GunAimCorrectionSync builds the same layout.
static constexpr uint64_t kOmniEmuGunCalibrationPayloadSize = 8;
static constexpr uint64_t kOmniEmuGunCalibrationReportSizeWithID = 9;

struct OmniEmuGunCalibration
{
    bool valid = false;
    uint16_t xMin = 0;
    uint16_t xMax = kOmniEmuGunVirtualAxisMax;
    uint16_t yMin = 0;
    uint16_t yMax = kOmniEmuGunVirtualAxisMax;
};

// Both take the registry lock internally and copy the value in or out;
// safe from any dispatch queue.
void OmniEmuGunCalibrationSet(uint32_t slot, const OmniEmuGunCalibration & calibration);
OmniEmuGunCalibration OmniEmuGunCalibrationGet(uint32_t slot);

// Maps a raw axis value through [min, max] onto 0..4095, clamped.
static inline uint16_t OmniEmuGunCalibrateAxis(uint32_t raw, uint16_t min, uint16_t max)
{
    if (max <= min) {
        return (uint16_t)(raw > kOmniEmuGunVirtualAxisMax ? kOmniEmuGunVirtualAxisMax : raw);
    }
    if (raw <= min) {
        return 0;
    }
    if (raw >= max) {
        return (uint16_t)kOmniEmuGunVirtualAxisMax;
    }
    return (uint16_t)(((raw - min) * kOmniEmuGunVirtualAxisMax) / (uint32_t)(max - min));
}

// --- Gun registry (defined in OmniEmuGunHIDRoot.cpp) -----------------------
//
// Process-wide table of gun slots, shared by every OmniEmuGunRealDevice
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
// nullptr). Release them with OmniEmuGunSlotDevicesRelease.
struct OmniEmuGunSlotDevices
{
    OmniEmuGunHIDVirtualDevice * mouse = nullptr;
    OmniEmuGunHIDVirtualDevice * stick = nullptr;
    OmniEmuGunHIDVirtualDevice * pad = nullptr;
};

// Makes sure the registry lock exists. Returns false when it cannot be
// allocated; every other registry function then fails closed.
bool OmniEmuGunRegistryPrepare();

// Binds `locationID` to a slot (reusing the slot already bound to that
// location) and adds one user. Returns the 1-based slot number, or
// kOmniEmuGunInvalidSlot when every slot belongs to another location.
// Each successful Attach must be balanced by exactly one Detach.
uint32_t OmniEmuGunRegistryAttach(uint64_t locationID, uint32_t productID);

// Removes one user of `slot`. Devices created by `owner` are taken out
// of the slot and released (outside the lock); the location binding is
// dropped when the last user leaves.
void OmniEmuGunRegistryDetach(uint32_t slot, const void * owner);

// Reserves creation of the slot's `kind` device for `owner`. Returns
// true when the caller must now Create() the device and report the
// outcome with OmniEmuGunRegistryInstallDevice; false when the device
// already exists or another instance is creating it.
bool OmniEmuGunRegistryClaimDevice(uint32_t slot, uint32_t kind, const void * owner);

// Completes a claim. `device` is the +1 reference from Create() (the
// slot takes it over) or nullptr when creation failed (claim dropped).
// DRIVERKIT_CONSUMED: the reference is always consumed, even on failure.
void OmniEmuGunRegistryInstallDevice(uint32_t slot, uint32_t kind, const void * owner, DRIVERKIT_CONSUMED OmniEmuGunHIDVirtualDevice * device);

// True when the slot's `kind` device exists or is being created by
// another instance right now.
bool OmniEmuGunRegistryHasDevice(uint32_t slot, uint32_t kind);

// Copies the slot's devices into `devices`, each retained under the
// lock. Always pair with OmniEmuGunSlotDevicesRelease.
void OmniEmuGunRegistryCopyDevices(uint32_t slot, OmniEmuGunSlotDevices * devices);
void OmniEmuGunSlotDevicesRelease(OmniEmuGunSlotDevices * devices);
