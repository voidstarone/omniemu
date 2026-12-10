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

// SDL player index of gun slot 1's pad is kMamerGunPadFirstGamePadNumber - 1;
// slot N uses number + N - 1. High numbers keep the guns clear of the
// low indexes real controllers take. Mamer's SDL bindings depend on
// these values (GunSDLIdentity.padPlayerIndex) - change both together.
static constexpr uint32_t kMamerGunPadFirstGamePadNumber = 9;

class MamerGunHIDVirtualDevice;

// One slot per physical gun; owns the gun's virtual devices. Shared by
// the root (registry) and the real device (report forwarding), so both
// translation units must see this one definition.
struct MamerGunSlot
{
    MamerGunHIDVirtualDevice * mouse = nullptr;
    MamerGunHIDVirtualDevice * stick = nullptr;
    MamerGunHIDVirtualDevice * pad = nullptr;
    uint32_t slotNumber = 0;
    uint64_t locationID = 0;
};

// Per-slot aim calibration, in virtual axis units (0..4095): the raw
// span one gun covers when aimed edge to edge. The camera sees more than
// the screen, so raw aim never reaches all four edges; the stick and pad
// rescale X/Y through these bounds so every emulator gets full-range
// aim. The mouse stays raw (MAME and Mamer calibrate it themselves).
// Sent by Mamer as feature report kMamerGunCalibrationReportID on the
// slot's stick; kept per slot number so it survives replugs.
static constexpr uint8_t kMamerGunCalibrationReportID = 2;

struct MamerGunCalibration
{
    bool valid = false;
    uint16_t xMin = 0;
    uint16_t xMax = 4095;
    uint16_t yMin = 0;
    uint16_t yMax = 4095;
};

void MamerGunCalibrationSet(uint32_t slot, const MamerGunCalibration & calibration);
MamerGunCalibration MamerGunCalibrationGet(uint32_t slot);

// Maps a raw axis value through [min, max] onto 0..4095, clamped.
static inline uint16_t MamerGunCalibrateAxis(uint32_t raw, uint16_t min, uint16_t max)
{
    if (max <= min) {
        return (uint16_t)(raw > 4095 ? 4095 : raw);
    }
    if (raw <= min) {
        return 0;
    }
    if (raw >= max) {
        return 4095;
    }
    return (uint16_t)(((raw - min) * 4095u) / (uint32_t)(max - min));
}

