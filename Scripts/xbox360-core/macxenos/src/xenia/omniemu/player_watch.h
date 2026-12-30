// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_PLAYER_WATCH_H_
#define XENIA_OMNIEMU_PLAYER_WATCH_H_

#include <functional>
#include <thread>

#include "xenia/omniemu/host_link.h"

namespace xe {
namespace omniemu {

// Follows the player from a thread of its own, so that the process ends with it
// whatever the emulator is doing.
class PlayerWatch {
 public:
  PlayerWatch(const HostLink& link, std::function<void(bool)> on_pause,
              std::function<void()> on_quit)
      : link_(link),
        on_pause_(std::move(on_pause)),
        on_quit_(std::move(on_quit)) {}

  // Until the process ends.
  void Start();

 private:
  void Run();

  const HostLink& link_;
  std::function<void(bool)> on_pause_;
  std::function<void()> on_quit_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_PLAYER_WATCH_H_
