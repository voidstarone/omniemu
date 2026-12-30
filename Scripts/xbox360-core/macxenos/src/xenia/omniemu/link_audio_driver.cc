// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/link_audio_driver.h"

#include <chrono>

#include "xenia/apu/apu_flags.h"
#include "xenia/apu/conversion.h"

namespace xe {
namespace omniemu {

using ::omniemu::kAudioCapacity;
using ::omniemu::kSampleRate;

LinkAudioDriver::LinkAudioDriver(::omniemu::AudioPort& port,
                                 const AudioFormat& format,
                                 xe::threading::Semaphore* semaphore)
    : port_(port), format_(format), semaphore_(semaphore) {}

LinkAudioDriver::~LinkAudioDriver() { Shutdown(); }

bool LinkAudioDriver::Initialize() {
  is_running_ = true;
  release_thread_ = std::thread([this] {
    xe::threading::set_name("OmniEmu Audio");
    while (is_running_.load(std::memory_order_relaxed)) {
      ReleasePlayedFrames();
      std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
  });
  return true;
}

void LinkAudioDriver::Shutdown() {
  if (!is_running_.exchange(false)) {
    return;
  }
  release_thread_.join();
  port_.is_open.store(0, std::memory_order_release);
}

void LinkAudioDriver::SubmitFrame(float* samples) {
  std::vector<float> stereo = MixToStereo(samples);
  if (format_.frequency != kSampleRate) {
    stereo = Resample(stereo);
  }
  Write(stereo);
}

std::vector<float> LinkAudioDriver::MixToStereo(const float* samples) const {
  const uint32_t count = format_.samples();
  std::vector<float> stereo(size_t(count) * 2);
  if (cvars::mute) {
    return stereo;
  }
  if (format_.is_guest_order) {
    apu::conversion::sequential_6_BE_to_interleaved_2_LE(stereo.data(), samples,
                                                         count);
  } else {
    // The music player's: a front pair, whatever follows it.
    for (uint32_t i = 0; i < count; ++i) {
      stereo[i * 2] = samples[i * format_.channels];
      stereo[i * 2 + 1] = samples[i * format_.channels + 1];
    }
  }
  const float volume = float(cvars::volume) / 100.0f;
  for (float& sample : stereo) {
    sample *= volume;
  }
  return stereo;
}

std::vector<float> LinkAudioDriver::Resample(const std::vector<float>& stereo) {
  const double step = double(format_.frequency) / kSampleRate;
  const size_t count = stereo.size() / 2;
  std::vector<float> resampled;
  resampled.reserve(size_t(double(stereo.size()) / step) + 4);
  // Position 0 is the last frame of the one before.
  for (; position_ < double(count); position_ += step) {
    const size_t next = size_t(position_);
    const float part = float(position_ - double(next));
    const float left = next ? stereo[(next - 1) * 2] : last_left_;
    const float right = next ? stereo[(next - 1) * 2 + 1] : last_right_;
    resampled.push_back(left + (stereo[next * 2] - left) * part);
    resampled.push_back(right + (stereo[next * 2 + 1] - right) * part);
  }
  position_ -= double(count);
  last_left_ = stereo[(count - 1) * 2];
  last_right_ = stereo[(count - 1) * 2 + 1];
  return resampled;
}

void LinkAudioDriver::Write(std::span<const float> stereo) {
  const uint32_t count = uint32_t(stereo.size() / 2);
  const uint32_t start = port_.written.load(std::memory_order_relaxed);
  uint32_t end = start;
  // Never full: the semaphore's count is lower.
  if (port_.Filled() + count <= kAudioCapacity) {
    for (uint32_t i = 0; i < count; ++i) {
      const uint32_t place = ((start + i) % kAudioCapacity) * 2;
      port_.samples[place] = stereo[i * 2];
      port_.samples[place + 1] = stereo[i * 2 + 1];
    }
    end += count;
    port_.written.store(end, std::memory_order_release);
  }
  std::lock_guard<std::mutex> lock(mutex_);
  frame_ends_.push_back(end);
}

void LinkAudioDriver::ReleasePlayedFrames() {
  const uint32_t read = port_.read.load(std::memory_order_acquire);
  std::lock_guard<std::mutex> lock(mutex_);
  // The counts wrap, so their difference tells which is ahead.
  while (!frame_ends_.empty() && int32_t(read - frame_ends_.front()) >= 0) {
    frame_ends_.pop_front();
    semaphore_->Release(1, nullptr);
  }
}

}  // namespace omniemu
}  // namespace xe
