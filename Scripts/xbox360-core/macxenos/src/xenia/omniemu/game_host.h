// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_GAME_HOST_H_
#define XENIA_OMNIEMU_GAME_HOST_H_

#include <atomic>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "xenia/emulator.h"
#include "xenia/omniemu/display_settings.h"
#include "xenia/omniemu/host_context.h"
#include "xenia/omniemu/host_link.h"
#include "xenia/omniemu/link_frame_sink.h"
#include "xenia/omniemu/offscreen_window.h"
#include "xenia/omniemu/player_profiles.h"
#include "xenia/omniemu/relaunch.h"
#include "xenia/ui/imgui_drawer.h"
#include "xenia/ui/immediate_drawer.h"

namespace xe {
namespace omniemu {

struct GameFolders {
  // Settings, installed parts of games, patches.
  std::filesystem::path storage;
  // Profiles, saved games and downloads.
  std::filesystem::path content;
  // Compiled shaders.
  std::filesystem::path cache;
};

// Runs one game for the player. Lives until the process ends.
class GameHost {
 public:
  GameHost(HostContext& context, const HostLink& link,
           const LaunchArguments& arguments, const GameFolders& folders);

  // Sets the emulator up and starts the game; ends with the game. For a thread
  // of its own, while the context runs.
  void Play(const std::filesystem::path& game);

  // Both on the UI thread.
  void SetPaused(bool is_paused);
  [[noreturn]] void Exit(int code);

 private:
  bool SetUp();
  void MountCacheDrives();
  void SetUpPainting();
  X_STATUS Launch(const std::filesystem::path& game);
  void LaunchOther(const std::vector<std::string>& arguments);
  void End(int code, const std::string& reason);
  void SaveShaders();

  HostContext& context_;
  const HostLink& link_;
  const LaunchArguments& arguments_;
  LinkFrameSink frame_sink_;
  std::unique_ptr<Emulator> emulator_;
  std::unique_ptr<OffscreenWindow> window_;
  std::unique_ptr<ui::ImGuiDrawer> imgui_drawer_;
  std::unique_ptr<ui::ImmediateDrawer> immediate_drawer_;
  std::unique_ptr<DisplaySettings> display_settings_;
  std::unique_ptr<PlayerProfiles> profiles_;
  bool is_paused_ = false;
  // The game ends because it asked for another one.
  std::atomic<bool> is_being_replaced_ = false;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_GAME_HOST_H_
