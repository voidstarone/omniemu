// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_RELAUNCH_H_
#define XENIA_OMNIEMU_RELAUNCH_H_

#include <string>
#include <vector>

#include "xenia/omniemu/host_link.h"

namespace xe {
namespace omniemu {

// What this program was started with, to start it over with.
class LaunchArguments {
 public:
  LaunchArguments(int argc, char** argv) : words_(argv, argv + argc) {}

  // Replaces this program by a new run of itself: same process, so the player
  // keeps its child. `next` takes the place of the last title's own arguments.
  // Returns only when that failed.
  void Relaunch(const HostLink& link,
                const std::vector<std::string>& next) const;

 private:
  std::vector<std::string> words_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_RELAUNCH_H_
