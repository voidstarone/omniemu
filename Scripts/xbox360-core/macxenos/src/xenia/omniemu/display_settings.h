// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_DISPLAY_SETTINGS_H_
#define XENIA_OMNIEMU_DISPLAY_SETTINGS_H_

#include "xenia/emulator.h"

namespace xe {
namespace omniemu {

// How a finished picture is smoothed and enlarged. A game's own settings can
// change that, so it applies again when they are read.
class DisplaySettings final : public Emulator::GameConfigLoadCallback {
 public:
  explicit DisplaySettings(Emulator& emulator)
      : GameConfigLoadCallback(emulator), emulator_(emulator) {}

  // On the UI thread, once the emulator is set up.
  void Apply();

 private:
  void PostGameConfigLoad() override { Apply(); }

  Emulator& emulator_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_DISPLAY_SETTINGS_H_
