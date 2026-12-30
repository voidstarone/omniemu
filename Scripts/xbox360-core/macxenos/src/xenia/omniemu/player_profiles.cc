// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/player_profiles.h"

#include "xenia/base/logging.h"

namespace xe {
namespace omniemu {

void PlayerProfiles::SignIn(uint32_t player) {
  if (manager_.GetProfile(uint8_t(player))) {
    return;
  }
  const std::string name = "Player " + std::to_string(player + 1);
  auto xuid = Find(name);
  if (!xuid) {
    manager_.CreateProfile(name, false);
    xuid = Find(name);
  }
  if (!xuid) {
    XELOGE("OmniEmu: cannot make a profile for {}", name);
    return;
  }
  manager_.Login(*xuid, uint8_t(player));
}

std::optional<uint64_t> PlayerProfiles::Find(const std::string& name) const {
  for (const auto& [xuid, account] : *manager_.GetAccounts()) {
    if (account.GetGamertagString() == name) {
      return xuid;
    }
  }
  return std::nullopt;
}

}  // namespace omniemu
}  // namespace xe
