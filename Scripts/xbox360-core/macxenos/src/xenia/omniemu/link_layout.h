// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

// The memory the libretro core and macXenos share: fixed-width fields and
// lock-free atomics only. The file starts as zeros.

#ifndef XENIA_OMNIEMU_LINK_LAYOUT_H_
#define XENIA_OMNIEMU_LINK_LAYOUT_H_

#include <array>
#include <atomic>
#include <cstdint>

namespace omniemu {

constexpr uint32_t kLinkMagic = 0x30363358;
constexpr uint32_t kLinkVersion = 1;
// Names the file with the shared memory, for macXenos.
constexpr const char* kLinkVariable = "OMNIEMU_LINK";

constexpr uint32_t kMaxWidth = 3840;
constexpr uint32_t kMaxHeight = 2160;
constexpr uint32_t kPadCount = 4;
constexpr uint32_t kSampleRate = 48000;
// A game has up to eight sound outputs, and the console's own music player one.
constexpr uint32_t kAudioPortCount = 10;
// Stereo frames per port; a power of two. The music player is over a second
// ahead.
constexpr uint32_t kAudioCapacity = 131072;

static_assert(std::atomic<uint32_t>::is_always_lock_free);
static_assert(std::atomic<float>::is_always_lock_free);

struct Picture {
  uint32_t width;
  uint32_t height;
  // XRGB8888, tightly packed.
  std::array<uint32_t, kMaxWidth * kMaxHeight> pixels;
};

// Three pictures: the writer fills one, the reader shows one, and the third
// waits in between. Neither side ever waits for the other.
struct PictureExchange {
  static constexpr uint32_t kFresh = 4;

  // The waiting picture's index, with kFresh until it is read.
  std::atomic<uint32_t> waiting;
  // The writer's own index. It is here because a game that starts another
  // replaces the writer's process.
  uint32_t writing;
  std::array<Picture, 3> pictures;

  Picture& Writable() { return pictures[writing]; }

  void Publish() {
    writing = waiting.exchange(writing | kFresh, std::memory_order_acq_rel) & 3;
  }

  bool Take(uint32_t& reading) {
    if (!(waiting.load(std::memory_order_acquire) & kFresh)) {
      return false;
    }
    reading = waiting.exchange(reading, std::memory_order_acq_rel) & 3;
    return true;
  }
};

// One of the game's sound outputs. The counts run on and wrap.
struct AudioPort {
  std::atomic<uint32_t> is_open;
  std::atomic<uint32_t> is_paused;
  std::atomic<float> gain;
  std::atomic<uint32_t> written;
  std::atomic<uint32_t> read;
  std::array<float, kAudioCapacity * 2> samples;

  uint32_t Filled() const {
    return written.load(std::memory_order_acquire) -
           read.load(std::memory_order_acquire);
  }
};

struct Pad {
  // XINPUT_GAMEPAD button bits.
  std::atomic<uint32_t> buttons;
  // Left x and y, right x and y, -32768 to 32767, up and right positive.
  std::array<std::atomic<int32_t>, 4> sticks;
  // Left and right, 0 to 255.
  std::array<std::atomic<uint32_t>, 2> triggers;
  // Large motor in the low half, small motor in the high half.
  std::atomic<uint32_t> rumble;
  // Set by macXenos once the player takes part.
  std::atomic<uint32_t> has_joined;
};

struct Link {
  uint32_t magic;
  uint32_t version;
  // The player's process, macXenos's parent for as long as it lives.
  int32_t player;
  // Goes up with every frame the player runs; stands still while paused.
  std::atomic<uint32_t> beat;
  std::atomic<uint32_t> should_quit;
  // Why macXenos ended the game by itself, if it did: text ending in a zero,
  // written before has_reason.
  std::atomic<uint32_t> has_reason;
  std::array<char, 512> reason;
  std::array<Pad, kPadCount> pads;
  std::array<AudioPort, kAudioPortCount> audio;
  PictureExchange picture;
};

}  // namespace omniemu

#endif  // XENIA_OMNIEMU_LINK_LAYOUT_H_
