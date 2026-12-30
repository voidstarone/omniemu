// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_LINK_AUDIO_SYSTEM_H_
#define XENIA_OMNIEMU_LINK_AUDIO_SYSTEM_H_

#include <mutex>
#include <string>

#include "xenia/apu/audio_system.h"
#include "xenia/omniemu/link_audio_driver.h"
#include "xenia/omniemu/link_layout.h"

namespace xe {
namespace omniemu {

// Plays the game's sound outputs through the player.
class LinkAudioSystem final : public apu::AudioSystem {
 public:
  LinkAudioSystem(cpu::Processor* processor, ::omniemu::Link& link)
      : AudioSystem(processor), link_(link) {}

  std::string name() const override { return "OmniEmu"; }

  apu::AudioDriver* CreateDriver(xe::threading::Semaphore* semaphore,
                                 uint32_t frequency, uint32_t channels,
                                 bool need_format_conversion) override;

 private:
  X_STATUS CreateDriver(size_t index, xe::threading::Semaphore* semaphore,
                        apu::AudioDriver** out_driver) override;
  void DestroyDriver(apu::AudioDriver* driver) override;

  ::omniemu::AudioPort* TakePort();

  ::omniemu::Link& link_;
  std::mutex mutex_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_LINK_AUDIO_SYSTEM_H_
