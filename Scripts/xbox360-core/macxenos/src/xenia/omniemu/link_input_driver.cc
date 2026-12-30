// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/link_input_driver.h"

#include <bit>
#include <cstring>
#include <limits>
#include <utility>

#include "xenia/ui/virtual_key.h"

namespace xe {
namespace omniemu {

using namespace xe::hid;
using ::omniemu::kPadCount;
using ui::VirtualKey;

namespace {

constexpr uint32_t kAllButtons = 0xF7FF;

// Bits 0 to 15 are the button field; then come the left stick's directions and
// the triggers.
constexpr std::array<VirtualKey, 22> kKeystrokes{
    VirtualKey::kXInputPadDpadUp,      VirtualKey::kXInputPadDpadDown,
    VirtualKey::kXInputPadDpadLeft,    VirtualKey::kXInputPadDpadRight,
    VirtualKey::kXInputPadStart,       VirtualKey::kXInputPadBack,
    VirtualKey::kXInputPadLThumbPress, VirtualKey::kXInputPadRThumbPress,
    VirtualKey::kXInputPadLShoulder,   VirtualKey::kXInputPadRShoulder,
    VirtualKey::kXInputPadGuide,       VirtualKey::kNone,
    VirtualKey::kXInputPadA,           VirtualKey::kXInputPadB,
    VirtualKey::kXInputPadX,           VirtualKey::kXInputPadY,
    VirtualKey::kXInputPadLThumbUp,    VirtualKey::kXInputPadLThumbDown,
    VirtualKey::kXInputPadLThumbRight, VirtualKey::kXInputPadLThumbLeft,
    VirtualKey::kXInputPadLTrigger,    VirtualKey::kXInputPadRTrigger,
};

uint32_t KeystrokeBits(const X_INPUT_GAMEPAD& gamepad) {
  const int32_t x = gamepad.thumb_lx;
  const int32_t y = gamepad.thumb_ly;
  constexpr int32_t kStick = X_INPUT_GAMEPAD_LEFT_THUMB_DEADZONE;
  constexpr uint8_t kTrigger = X_INPUT_GAMEPAD_TRIGGER_THRESHOLD;
  return (gamepad.buttons & kAllButtons) | uint32_t(y > kStick) << 16 |
         uint32_t(y < -kStick) << 17 | uint32_t(x > kStick) << 18 |
         uint32_t(x < -kStick) << 19 |
         uint32_t(gamepad.left_trigger > kTrigger) << 20 |
         uint32_t(gamepad.right_trigger > kTrigger) << 21;
}

}  // namespace

LinkInputDriver::LinkInputDriver(ui::Window* window,
                                 std::array<::omniemu::Pad, kPadCount>& pads,
                                 std::function<void(uint32_t)> on_join)
    : InputDriver(window, 0), pads_(pads), on_join_(std::move(on_join)) {
  pads_[0].has_joined.store(1, std::memory_order_relaxed);
}

X_RESULT LinkInputDriver::GetCapabilities(uint32_t user_index, uint32_t flags,
                                          X_INPUT_CAPABILITIES* out_caps) {
  if (!IsPresent(user_index)) {
    return X_ERROR_DEVICE_NOT_CONNECTED;
  }
  if (!out_caps) {
    return X_ERROR_INVALID_PARAMETER;
  }
  *out_caps = {};
  out_caps->type = XINPUT_DEVTYPE_GAMEPAD;
  out_caps->sub_type = XINPUT_DEVSUBTYPE_GAMEPAD;
  out_caps->flags = X_INPUT_CAPS_FFB_SUPPORTED;
  out_caps->gamepad.buttons = kAllButtons;
  out_caps->gamepad.left_trigger = std::numeric_limits<uint8_t>::max();
  out_caps->gamepad.right_trigger = std::numeric_limits<uint8_t>::max();
  out_caps->gamepad.thumb_lx = std::numeric_limits<int16_t>::max();
  out_caps->gamepad.thumb_ly = std::numeric_limits<int16_t>::max();
  out_caps->gamepad.thumb_rx = std::numeric_limits<int16_t>::max();
  out_caps->gamepad.thumb_ry = std::numeric_limits<int16_t>::max();
  out_caps->vibration.left_motor_speed = std::numeric_limits<uint16_t>::max();
  out_caps->vibration.right_motor_speed = std::numeric_limits<uint16_t>::max();
  return X_ERROR_SUCCESS;
}

X_RESULT LinkInputDriver::GetState(uint32_t user_index,
                                   X_INPUT_STATE* out_state) {
  if (!IsPresent(user_index)) {
    return X_ERROR_DEVICE_NOT_CONNECTED;
  }
  if (!out_state) {
    return X_ERROR_INVALID_PARAMETER;
  }
  const X_INPUT_GAMEPAD gamepad = Read(user_index);
  std::lock_guard<std::mutex> lock(mutex_);
  Known& known = known_[user_index];
  if (std::memcmp(&known.gamepad, &gamepad, sizeof(gamepad)) != 0) {
    known.gamepad = gamepad;
    ++known.packet_number;
  }
  out_state->packet_number = known.packet_number;
  out_state->gamepad = gamepad;
  return X_ERROR_SUCCESS;
}

X_RESULT LinkInputDriver::SetState(uint32_t user_index,
                                   X_INPUT_VIBRATION* vibration) {
  if (!IsPresent(user_index)) {
    return X_ERROR_DEVICE_NOT_CONNECTED;
  }
  const uint32_t large = vibration->left_motor_speed;
  const uint32_t small = vibration->right_motor_speed;
  pads_[user_index].rumble.store(large | small << 16,
                                 std::memory_order_release);
  return X_ERROR_SUCCESS;
}

X_RESULT LinkInputDriver::GetKeystroke(uint32_t user_index, uint32_t flags,
                                       X_INPUT_KEYSTROKE* out_keystroke) {
  if (user_index != XUserIndexAny) {
    return IsPresent(user_index) ? NextKeystroke(user_index, out_keystroke)
                                 : X_ERROR_DEVICE_NOT_CONNECTED;
  }
  for (uint32_t i = 0; i < kPadCount; ++i) {
    if (IsPresent(i) && NextKeystroke(i, out_keystroke) == X_ERROR_SUCCESS) {
      return X_ERROR_SUCCESS;
    }
  }
  return X_ERROR_EMPTY;
}

bool LinkInputDriver::GetControllerIdentity(uint32_t user_index,
                                            ControllerIdentity* out_identity) {
  if (!IsPresent(user_index) || !out_identity) {
    return false;
  }
  *out_identity = {true, ControllerKind::kXbox, "Xbox 360 Controller", true};
  return true;
}

bool LinkInputDriver::IsPresent(uint32_t user_index) {
  if (user_index >= kPadCount) {
    return false;
  }
  auto& pad = pads_[user_index];
  if (pad.has_joined.load(std::memory_order_acquire)) {
    return true;
  }
  if (!pad.buttons.load(std::memory_order_acquire)) {
    return false;
  }
  if (!pad.has_joined.exchange(1, std::memory_order_acq_rel)) {
    on_join_(user_index);
  }
  return true;
}

X_INPUT_GAMEPAD LinkInputDriver::Read(uint32_t user_index) const {
  const auto& pad = pads_[user_index];
  X_INPUT_GAMEPAD gamepad = {};
  gamepad.buttons = uint16_t(pad.buttons.load(std::memory_order_acquire));
  gamepad.left_trigger = uint8_t(pad.triggers[0].load());
  gamepad.right_trigger = uint8_t(pad.triggers[1].load());
  gamepad.thumb_lx = int16_t(pad.sticks[0].load());
  gamepad.thumb_ly = int16_t(pad.sticks[1].load());
  gamepad.thumb_rx = int16_t(pad.sticks[2].load());
  gamepad.thumb_ry = int16_t(pad.sticks[3].load());
  return gamepad;
}

X_RESULT LinkInputDriver::NextKeystroke(uint32_t user_index,
                                        X_INPUT_KEYSTROKE* out_keystroke) {
  if (out_keystroke) {
    *out_keystroke = {};
    out_keystroke->user_index = uint8_t(user_index);
  }
  const uint32_t current = KeystrokeBits(Read(user_index));
  std::lock_guard<std::mutex> lock(mutex_);
  uint32_t& told = known_[user_index].told;
  const uint32_t changed = current ^ told;
  if (!out_keystroke || !changed) {
    return X_ERROR_EMPTY;
  }
  // One at a time, what was let go first.
  const uint32_t released = changed & ~current;
  const uint32_t index =
      uint32_t(std::countr_zero(released ? released : changed));
  const uint32_t bit = uint32_t(1) << index;
  told ^= bit;
  out_keystroke->virtual_key = uint16_t(kKeystrokes[index]);
  out_keystroke->flags =
      (current & bit) ? X_INPUT_KEYSTROKE_KEYDOWN : X_INPUT_KEYSTROKE_KEYUP;
  return X_ERROR_SUCCESS;
}

}  // namespace omniemu
}  // namespace xe
