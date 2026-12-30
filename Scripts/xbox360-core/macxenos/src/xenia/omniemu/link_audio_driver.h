// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_LINK_AUDIO_DRIVER_H_
#define XENIA_OMNIEMU_LINK_AUDIO_DRIVER_H_

#include <atomic>
#include <cstdint>
#include <deque>
#include <mutex>
#include <span>
#include <thread>
#include <vector>

#include "xenia/apu/audio_driver.h"
#include "xenia/base/threading.h"
#include "xenia/omniemu/link_layout.h"

namespace xe {
namespace omniemu {

// How a stream of guest frames is laid out.
struct AudioFormat {
  uint32_t frequency;
  uint32_t channels;
  // Big-endian and one channel after another, as games give it; otherwise
  // interleaved in this machine's order.
  bool is_guest_order;

  uint32_t samples() const { return channels == 6 ? 256 : 768; }
};

// Writes one stream to a port, and lets the game make the next frame each time
// the player has played one: that keeps the game at the player's speed.
class LinkAudioDriver final : public apu::AudioDriver {
 public:
  // Closes the port, which is open already, when it shuts down.
  LinkAudioDriver(::omniemu::AudioPort& port, const AudioFormat& format,
                  xe::threading::Semaphore* semaphore);
  ~LinkAudioDriver() override;

  bool Initialize() override;
  void Shutdown() override;
  void SubmitFrame(float* samples) override;
  void Pause() override { port_.is_paused = 1; }
  void Resume() override { port_.is_paused = 0; }
  void SetVolume(float volume) override { port_.gain = volume; }

 private:
  // The frame as interleaved stereo at its own frequency.
  std::vector<float> MixToStereo(const float* samples) const;
  // The same at the player's frequency.
  std::vector<float> Resample(const std::vector<float>& stereo);
  void Write(std::span<const float> stereo);
  void ReleasePlayedFrames();

  ::omniemu::AudioPort& port_;
  const AudioFormat format_;
  xe::threading::Semaphore* semaphore_;

  // Where in the port each frame not yet played ends.
  std::mutex mutex_;
  std::deque<uint32_t> frame_ends_;

  // Resampling goes on from one frame to the next.
  double position_ = 0.0;
  float last_left_ = 0.0f;
  float last_right_ = 0.0f;

  std::atomic<bool> is_running_{false};
  std::thread release_thread_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_LINK_AUDIO_DRIVER_H_
