// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/game_host.h"

#include <algorithm>
#include <chrono>
#include <cstdlib>

#include "third_party/fmt/include/fmt/format.h"
#include "xenia/base/cvar.h"
#include "xenia/base/logging.h"
#include "xenia/config.h"
#include "xenia/cpu/console_keys.h"
#include "xenia/cpu/processor.h"
#include "xenia/gpu/command_processor.h"
#include "xenia/gpu/graphics_system.h"
#include "xenia/gpu/metal/metal_graphics_system.h"
#include "xenia/hid/input_system.h"
#include "xenia/kernel/kernel_state.h"
#include "xenia/kernel/xam/xam_module.h"
#include "xenia/kernel/xam/xam_state.h"
#include "xenia/kernel/xconfig.h"
#include "xenia/omniemu/link_audio_system.h"
#include "xenia/omniemu/link_input_driver.h"
#include "xenia/ui/graphics_provider.h"
#include "xenia/vfs/devices/host_path_device.h"
#include "xenia/vfs/virtual_file_system.h"

DEFINE_CVar(picture_width, 1920, "Width of the player's picture.", "OmniEmu",
            true, uint32_t);
DEFINE_CVar(picture_height, 1080, "Height of the player's picture.", "OmniEmu",
            true, uint32_t);
DEFINE_CVar(console_language, 0,
            "The console's language, an XLanguage; 0 leaves it.", "OmniEmu",
            true, uint32_t);

// Loader data of a game that another one starts, by the names they have in
// macXenos's own program.
DEFINE_transient_string(relaunch_module, "",
                        "Guest path of the module to boot.", "General");
DEFINE_CVar(launch_flags, 0, "Launch flags.", "General", true, uint32_t);
DEFINE_transient_string(launch_data, "", "Hex-encoded launch data.", "General");

DECLARE_bool(mount_cache);

namespace xe {
namespace omniemu {

namespace {

constexpr size_t kImGuiZOrder = 1;
constexpr const char* kHopsVariable = "XENIA_TITLE_RELAUNCH_HOPS";

std::string ToHex(const std::vector<uint8_t>& bytes) {
  std::string text;
  for (const uint8_t byte : bytes) {
    text += fmt::format("{:02X}", byte);
  }
  return text;
}

std::vector<uint8_t> FromHex(const std::string& text) {
  std::vector<uint8_t> bytes;
  for (size_t i = 0; i + 1 < text.size(); i += 2) {
    bytes.push_back(uint8_t(std::stoul(text.substr(i, 2), nullptr, 16)));
  }
  return bytes;
}

// Counts games starting each other. A game that asks for itself at every start
// would do so forever.
class RelaunchLimit {
 public:
  bool Allows() const { return hops_ < kMaxHops || HasRunForAWhile(); }

  void Count() const {
    const int hops = HasRunForAWhile() ? 1 : hops_ + 1;
    setenv(kHopsVariable, std::to_string(hops).c_str(), 1);
  }

 private:
  using Clock = std::chrono::steady_clock;
  static constexpr int kMaxHops = 4;

  // Then it was meant, and is no loop.
  bool HasRunForAWhile() const {
    return Clock::now() - start_ > std::chrono::seconds(60);
  }

  static int Hops() {
    const char* text = std::getenv(kHopsVariable);
    return text ? std::atoi(text) : 0;
  }

  Clock::time_point start_ = Clock::now();
  int hops_ = Hops();
};

const RelaunchLimit relaunch_limit;

}  // namespace

GameHost::GameHost(HostContext& context, const HostLink& link,
                   const LaunchArguments& arguments, const GameFolders& folders)
    : context_(context),
      link_(link),
      arguments_(arguments),
      frame_sink_(
          link.memory().picture,
          std::clamp(cvars::picture_width, 640u, ::omniemu::kMaxWidth),
          std::clamp(cvars::picture_height, 360u, ::omniemu::kMaxHeight)),
      emulator_(std::make_unique<Emulator>("", folders.storage, folders.content,
                                           folders.cache)),
      window_(std::make_unique<OffscreenWindow>(context, frame_sink_)) {
  window_->Open();
  imgui_drawer_ =
      std::make_unique<ui::ImGuiDrawer>(window_.get(), kImGuiZOrder);
  display_settings_ = std::make_unique<DisplaySettings>(*emulator_);
}

void GameHost::Play(const std::filesystem::path& game) {
  if (!SetUp()) {
    return;
  }
  X_STATUS result = X_STATUS_UNSUCCESSFUL;
  context_.CallInUIThreadSynchronous([&] { result = Launch(game); });
  if (XFAILED(result) && cpu::ConsoleKeys::shared().is_missed()) {
    End(EXIT_FAILURE,
        "This game is encrypted, and OmniEmu does not have the console's key. "
        "Drag your keys.txt onto OmniEmu's library to add it");
    return;
  }
  if (XFAILED(result)) {
    End(EXIT_FAILURE,
        fmt::format("{} is not an Xbox 360 game that macXenos can start "
                    "(error {:08X})",
                    xe::path_to_utf8(game.filename()), uint32_t(result)));
    return;
  }
  emulator_->WaitUntilExit();
  if (is_being_replaced_) {
    return;
  }
  End(EXIT_SUCCESS, "The game ended itself");
}

bool GameHost::SetUp() {
  ::omniemu::Link& memory = link_.memory();
  const X_STATUS result = emulator_->Setup(
      window_.get(), imgui_drawer_.get(), true,
      [&memory](cpu::Processor* processor) {
        return std::make_unique<LinkAudioSystem>(processor, memory);
      },
      [] { return std::make_unique<gpu::metal::MetalGraphicsSystem>(); },
      [this, &memory](ui::Window* window) {
        std::vector<std::unique_ptr<hid::InputDriver>> drivers;
        drivers.push_back(std::make_unique<LinkInputDriver>(
            window, memory.pads, [this](uint32_t pad) {
              context_.CallInUIThreadDeferred(
                  [this, pad] { profiles_->SignIn(pad); });
            }));
        return drivers;
      });
  if (XFAILED(result)) {
    End(EXIT_FAILURE,
        fmt::format("macXenos cannot start (error {:08X})", uint32_t(result)));
    return false;
  }

  kernel::KernelState* kernel_state = emulator_->kernel_state();
  if (cvars::console_language) {
    const uint32_t language = xe::byte_swap(cvars::console_language);
    kernel_state->xconfig()->WriteSetting(kernel::XCONFIG_USER_CATEGORY,
                                          kernel::XCONFIG_USER_LANGUAGE,
                                          &language);
  }
  profiles_ = std::make_unique<PlayerProfiles>(
      *kernel_state->xam_state()->profile_manager());
  MountCacheDrives();
  emulator_->set_on_launch_new_title(
      [this](const std::string& game, const std::string& module, uint32_t flags,
             const std::vector<uint8_t>& data, const std::string& package) {
        LaunchOther({"--log_append=true", "--relaunch_module=" + module,
                     "--relaunch_package=" + package,
                     fmt::format("--launch_flags={}", flags),
                     "--launch_data=" + ToHex(data), "--target=" + game});
      });
  context_.CallInUIThreadSynchronous([this] {
    SetUpPainting();
    auto& pads = link_.memory().pads;
    for (uint32_t i = 0; i < pads.size(); ++i) {
      if (pads[i].has_joined) {
        profiles_->SignIn(i);
      }
    }
  });
  return true;
}

void GameHost::MountCacheDrives() {
  if (!cvars::mount_cache) {
    return;
  }
  vfs::VirtualFileSystem* files = emulator_->file_system();
  // "cache" last: paths are matched by how they begin.
  for (const std::string name : {"cache0", "cache1", "cache"}) {
    const std::string mount_path = "\\" + xe::utf8::upper_ascii(name);
    auto device = std::make_unique<vfs::HostPathDevice>(
        mount_path, emulator_->storage_root() / name, false);
    if (!device->Initialize() || !files->RegisterDevice(std::move(device))) {
      XELOGE("OmniEmu: cannot mount {}", name);
      continue;
    }
    files->RegisterSymbolicLink(name + ":", mount_path);
  }
}

void GameHost::SetUpPainting() {
  gpu::GraphicsSystem* graphics = emulator_->graphics_system();
  ui::Presenter* presenter = graphics->presenter();
  display_settings_->Apply();
  window_->SetPresenter(presenter);
  immediate_drawer_ = graphics->provider()->CreateImmediateDrawer();
  if (immediate_drawer_) {
    immediate_drawer_->SetPresenter(presenter);
    imgui_drawer_->SetPresenterAndImmediateDrawer(presenter,
                                                  immediate_drawer_.get());
  }
}

X_STATUS GameHost::Launch(const std::filesystem::path& game) {
  auto xam = emulator_->kernel_state()->GetKernelModule<kernel::xam::XamModule>(
      "xam.xex");
  auto& loader_data = xam->loader_data();
  // Before the start: a game may ask for it at once.
  if (!cvars::relaunch_module.empty() || cvars::launch_flags ||
      !cvars::launch_data.empty()) {
    loader_data.launch_data_present = true;
    loader_data.launch_path = cvars::relaunch_module;
    loader_data.launch_flags = cvars::launch_flags;
    loader_data.launch_data = FromHex(cvars::launch_data);
  }
  const X_STATUS result = emulator_->LaunchPath(game);
  if (XSUCCEEDED(result)) {
    loader_data.host_path = xe::path_to_utf8(game);
  }
  return result;
}

void GameHost::LaunchOther(const std::vector<std::string>& arguments) {
  if (!relaunch_limit.Allows()) {
    End(EXIT_FAILURE, "The game keeps asking to be started again");
    return;
  }
  relaunch_limit.Count();
  is_being_replaced_ = true;
  if (emulator_->is_title_open()) {
    emulator_->TerminateTitle();
  }
  config::SaveConfig();
  // The game is gone, so nothing draws and no pause is needed.
  SaveShaders();
  xe::FlushLog();
  arguments_.Relaunch(link_, arguments);
  End(EXIT_FAILURE, "macXenos cannot start the game that this one asked for");
}

void GameHost::End(int code, const std::string& reason) {
  XELOGI("OmniEmu: {}", reason);
  link_.Explain(reason);
  context_.CallInUIThreadDeferred([this, code] { Exit(code); });
}

void GameHost::SetPaused(bool is_paused) {
  if (is_paused == is_paused_ || !emulator_->is_title_open()) {
    return;
  }
  is_paused_ = is_paused;
  hid::InputSystem* input = emulator_->input_system();
  // A thread stopped while it holds this lock would keep it.
  auto input_lock = input->lock();
  if (is_paused) {
    emulator_->processor()->SuspendGuestThreads();
    input->SuspendVibration();
  } else {
    input->ResumeVibration();
    emulator_->processor()->ResumeGuestThreads();
  }
  XELOGI("OmniEmu: {}", is_paused ? "paused" : "resumed");
}

void GameHost::Exit(int code) {
  SetPaused(false);
  config::SaveConfig();
  gpu::GraphicsSystem* graphics = emulator_->graphics_system();
  if (graphics && graphics->TryPause(std::chrono::seconds(2))) {
    SaveShaders();
  }
  xe::FlushLog();
  // Guest threads still run, so nothing may be destroyed under them.
  std::quick_exit(code);
}

void GameHost::SaveShaders() {
  gpu::GraphicsSystem* graphics = emulator_->graphics_system();
  if (graphics && graphics->command_processor()) {
    graphics->command_processor()->SaveShaderStorageToDisk();
  }
}

}  // namespace omniemu
}  // namespace xe
