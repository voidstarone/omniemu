// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_PLAYER_PROFILES_H_
#define XENIA_OMNIEMU_PLAYER_PROFILES_H_

#include <cstdint>
#include <optional>
#include <string>

#include "xenia/kernel/xam/profile_manager.h"

namespace xe {
namespace omniemu {

// Without a profile most games cannot save. Each player gets one of his own,
// made the first time he plays and signed in when his pad joins.
class PlayerProfiles {
 public:
  explicit PlayerProfiles(kernel::xam::ProfileManager& manager)
      : manager_(manager) {}

  void SignIn(uint32_t player);

 private:
  std::optional<uint64_t> Find(const std::string& name) const;

  kernel::xam::ProfileManager& manager_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_PLAYER_PROFILES_H_
