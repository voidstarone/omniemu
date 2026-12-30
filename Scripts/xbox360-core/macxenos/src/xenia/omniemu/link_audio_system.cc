// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/link_audio_system.h"

#include "xenia/apu/nop/nop_audio_driver.h"
#include "xenia/base/logging.h"

namespace xe {
namespace omniemu {

using apu::AudioDriver;

AudioDriver* LinkAudioSystem::CreateDriver(xe::threading::Semaphore* semaphore,
                                           uint32_t frequency,
                                           uint32_t channels,
                                           bool need_format_conversion) {
  AudioDriver* driver;
  if (::omniemu::AudioPort* port = TakePort()) {
    driver = new LinkAudioDriver(
        *port, {frequency, channels, need_format_conversion}, semaphore);
  } else {
    XELOGE("OmniEmu: no room for another sound output");
    driver = new apu::nop::NopAudioDriver(semaphore);
  }
  driver->Initialize();
  return driver;
}

X_STATUS LinkAudioSystem::CreateDriver(size_t index,
                                       xe::threading::Semaphore* semaphore,
                                       AudioDriver** out_driver) {
  *out_driver = CreateDriver(semaphore, AudioDriver::kFrameFrequencyDefault,
                             AudioDriver::kFrameChannelsDefault, true);
  return X_STATUS_SUCCESS;
}

void LinkAudioSystem::DestroyDriver(AudioDriver* driver) {
  driver->Shutdown();
  delete driver;
}

::omniemu::AudioPort* LinkAudioSystem::TakePort() {
  std::lock_guard<std::mutex> lock(mutex_);
  for (auto& port : link_.audio) {
    if (port.is_open.load(std::memory_order_acquire)) {
      continue;
    }
    port.written.store(port.read.load(std::memory_order_acquire),
                       std::memory_order_relaxed);
    port.is_paused = 0;
    port.gain = 1.0f;
    port.is_open.store(1, std::memory_order_release);
    return &port;
  }
  return nullptr;
}

}  // namespace omniemu
}  // namespace xe
