// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

// macXenos without a window, for the libretro core that starts it.

#include <unistd.h>

#include <cstdlib>
#include <thread>

#include "version.h"  // XE_BUILD_VERSION, XE_BUILD_COMMIT (generated)
#include "xenia/app/host_cache_version.h"
#include "xenia/base/cvar.h"
#include "xenia/base/filesystem.h"
#include "xenia/base/logging.h"
#include "xenia/base/memory.h"
#include "xenia/base/platform_arm64.h"
#include "xenia/config.h"
#include "xenia/omniemu/game_host.h"
#include "xenia/cpu/console_keys.h"
#include "xenia/omniemu/host_context.h"
#include "xenia/omniemu/host_link.h"
#include "xenia/omniemu/player_watch.h"
#include "xenia/omniemu/relaunch.h"

DEFINE_transient_path(target, "", "The game to run.", "General");
DEFINE_transient_path(storage_root, "", "Folder for settings and caches.",
                      "Storage");
DEFINE_transient_path(content_root, "",
                      "Folder for profiles, saved games and downloads.",
                      "Storage");

DECLARE_string(logged_profile_slot_0_xuid);
DECLARE_string(logged_profile_slot_1_xuid);
DECLARE_string(logged_profile_slot_2_xuid);
DECLARE_string(logged_profile_slot_3_xuid);

namespace {

// The emulator needs fixed addresses that a system library may have taken.
// Another start lays them out anew.
void ReserveAddresses(char** argv) {
  constexpr const char* kTriesVariable = "XENIA_ASLR_RETRY";
  constexpr int kMaxTries = 8;
  if (xe::memory::ReserveFixedRangesEarly()) {
    unsetenv(kTriesVariable);
    return;
  }
  const char* text = std::getenv(kTriesVariable);
  const int tries = text ? std::atoi(text) : 0;
  if (tries < kMaxTries) {
    setenv(kTriesVariable, std::to_string(tries + 1).c_str(), 1);
    execv(argv[0], argv);
  }
}

// Whoever has a pad is signed in, not whoever was the last time.
void ForgetSignedInProfiles() {
  cvars::logged_profile_slot_0_xuid.clear();
  cvars::logged_profile_slot_1_xuid.clear();
  cvars::logged_profile_slot_2_xuid.clear();
  cvars::logged_profile_slot_3_xuid.clear();
}

xe::omniemu::GameFolders PrepareFolders() {
  xe::omniemu::GameFolders folders{
      .storage = std::filesystem::absolute(cvars::storage_root),
      .content = std::filesystem::absolute(cvars::content_root),
      .cache = std::filesystem::absolute(cvars::storage_root) / "cache_host",
  };
  xe::app::ReconcileHostCacheVersion(
      folders.cache,
      xe::app::HostCacheVersionStamp(XE_BUILD_VERSION, XE_BUILD_COMMIT));
  return folders;
}

}  // namespace

int main(int argc, char** argv) {
  ReserveAddresses(argv);
  const auto link = xe::omniemu::HostLink::Open();
  if (!link) {
    return EXIT_FAILURE;
  }
  const xe::omniemu::LaunchArguments arguments(argc, argv);
  cvar::ParseLaunchArguments(argc, argv, "[game]", {"target"});
  if (cvars::storage_root.empty() || cvars::content_root.empty()) {
    link->Explain("No folders were given");
    return EXIT_FAILURE;
  }
  xe::InitializeLogging("macxenos");
  config::SetupConfig(std::filesystem::absolute(cvars::storage_root));
  xe::arm64::InitFeatureFlags();
  ForgetSignedInProfiles();
  xe::cpu::ConsoleKeys::shared().Load(
      std::filesystem::absolute(cvars::storage_root) / "keys.txt");

  xe::omniemu::HostContext context;
  // Neither is destroyed: the process ends while the game still runs.
  auto& host =
      *new xe::omniemu::GameHost(context, *link, arguments, PrepareFolders());
  auto& watch = *new xe::omniemu::PlayerWatch(
      *link,
      [&](bool is_paused) {
        context.CallInUIThreadDeferred(
            [&host, is_paused] { host.SetPaused(is_paused); });
      },
      [&] {
        context.CallInUIThreadDeferred([&host] { host.Exit(EXIT_SUCCESS); });
      });
  watch.Start();
  std::thread([&host, game = std::filesystem::absolute(cvars::target)] {
    xe::threading::set_name("Emulator");
    host.Play(game);
  }).detach();
  context.Run();
  return EXIT_SUCCESS;
}
