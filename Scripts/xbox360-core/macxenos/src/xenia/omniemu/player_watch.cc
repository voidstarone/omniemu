// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/player_watch.h"

#include <unistd.h>

#include <chrono>

#include "xenia/base/threading.h"

namespace xe {
namespace omniemu {

namespace {

using Clock = std::chrono::steady_clock;

constexpr auto kInterval = std::chrono::milliseconds(5);
// The player draws at least 50 times a second, so this is a pause and not a
// late frame.
constexpr auto kPauseAfter = std::chrono::milliseconds(400);
// Shorter than the core waits.
constexpr auto kQuitWithin = std::chrono::seconds(4);

}  // namespace

void PlayerWatch::Start() {
  std::thread([this] {
    xe::threading::set_name("OmniEmu Player");
    Run();
  }).detach();
}

void PlayerWatch::Run() {
  uint32_t last_beat = link_.memory().beat.load(std::memory_order_acquire);
  auto last_change = Clock::now();
  bool has_beaten = false;
  bool is_paused = false;
  while (link_.IsWanted()) {
    const uint32_t beat = link_.memory().beat.load(std::memory_order_acquire);
    const auto now = Clock::now();
    if (beat != last_beat) {
      last_beat = beat;
      last_change = now;
      has_beaten = true;
    }
    const bool should_pause = has_beaten && now - last_change > kPauseAfter;
    if (should_pause != is_paused) {
      is_paused = should_pause;
      on_pause_(is_paused);
    }
    std::this_thread::sleep_for(kInterval);
  }
  on_quit_();
  std::this_thread::sleep_for(kQuitWithin);
  _exit(EXIT_FAILURE);
}

}  // namespace omniemu
}  // namespace xe
