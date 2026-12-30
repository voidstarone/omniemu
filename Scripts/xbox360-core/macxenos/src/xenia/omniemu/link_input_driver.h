// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_LINK_INPUT_DRIVER_H_
#define XENIA_OMNIEMU_LINK_INPUT_DRIVER_H_

#include <array>
#include <functional>
#include <mutex>

#include "xenia/hid/input_driver.h"
#include "xenia/omniemu/link_layout.h"

namespace xe {
namespace omniemu {

// The player's pads. The first is always there; others join with a button, so
// that a game for one does not wait for four.
class LinkInputDriver final : public hid::InputDriver {
 public:
  // `on_join` gets the index of a pad that joined, on the thread that saw it.
  LinkInputDriver(ui::Window* window,
                  std::array<::omniemu::Pad, ::omniemu::kPadCount>& pads,
                  std::function<void(uint32_t)> on_join);

  X_STATUS Setup() override { return X_STATUS_SUCCESS; }
  X_RESULT GetCapabilities(uint32_t user_index, uint32_t flags,
                           hid::X_INPUT_CAPABILITIES* out_caps) override;
  X_RESULT GetState(uint32_t user_index,
                    hid::X_INPUT_STATE* out_state) override;
  X_RESULT SetState(uint32_t user_index,
                    hid::X_INPUT_VIBRATION* vibration) override;
  X_RESULT GetKeystroke(uint32_t user_index, uint32_t flags,
                        hid::X_INPUT_KEYSTROKE* out_keystroke) override;
  hid::InputType GetInputType() const override {
    return hid::InputType::Controller;
  }
  // The player has done what its user wants with the sticks.
  bool AppliesInputDeadzone() const override { return false; }
  bool GetControllerIdentity(uint32_t user_index,
                             hid::ControllerIdentity* out_identity) override;

 private:
  struct Known {
    hid::X_INPUT_GAMEPAD gamepad{};
    uint32_t packet_number = 0;
    // The buttons and directions GetKeystroke has told of.
    uint32_t told = 0;
  };

  bool IsPresent(uint32_t user_index);
  hid::X_INPUT_GAMEPAD Read(uint32_t user_index) const;
  X_RESULT NextKeystroke(uint32_t user_index,
                         hid::X_INPUT_KEYSTROKE* out_keystroke);

  std::array<::omniemu::Pad, ::omniemu::kPadCount>& pads_;
  std::function<void(uint32_t)> on_join_;
  std::mutex mutex_;
  std::array<Known, ::omniemu::kPadCount> known_{};
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_LINK_INPUT_DRIVER_H_
