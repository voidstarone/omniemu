// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

// The Super Nintendo, the Mega Drive and the Mega CD of ares as a libretro core.

#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include <libretro.h>

#include "games.hpp"
#include "machine.hpp"

namespace {

constexpr const char* region_option = "ares_region";

struct Player {
    retro_environment_t environment = nullptr;
    retro_video_refresh_t video = nullptr;
    retro_audio_sample_batch_t audio = nullptr;
    retro_input_poll_t poll = nullptr;
    retro_input_state_t state = nullptr;
    retro_log_printf_t log = nullptr;
} player;

struct {
    std::unique_ptr<GameLibrary> library;
    std::unique_ptr<Machine> machine;
    unsigned width = 0;
    unsigned height = 0;
    std::shared_ptr<vfs::directory> next_disc;
    /// Until it is asked for again, as counting takes as long as saving.
    size_t state_size = 0;
} core;

void Log(retro_log_level level, const std::string& text) {
    if (player.log) player.log(level, "[ares] %s\n", text.c_str());
}

std::string SystemFolder() {
    const char* folder = nullptr;
    return player.environment(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY, &folder) && folder ? folder : "";
}

std::string ChosenRegion() {
    retro_variable variable{region_option, nullptr};
    if (!player.environment(RETRO_ENVIRONMENT_GET_VARIABLE, &variable) || !variable.value) return {};
    const std::string value = variable.value;
    return value == "auto" ? "" : value;
}

retro_game_geometry Geometry() {
    const auto& reader = core.machine->Reader();
    const auto usual = reader.Usual(), largest = reader.Largest();
    const auto height = core.height ? core.height : usual.height;
    return {
        core.width ? core.width : usual.width, height,
        largest.width, largest.height, static_cast<float>(reader.Aspect(height)),
    };
}

void ShowPicture() {
    const auto& picture = core.machine->LastPicture();
    if (picture.pixels.empty()) return;
    if (picture.width != core.width || picture.height != core.height) {
        core.width = picture.width;
        core.height = picture.height;
        auto geometry = Geometry();
        player.environment(RETRO_ENVIRONMENT_SET_GEOMETRY, &geometry);
    }
    player.video(picture.pixels.data(), picture.width, picture.height, picture.pitch());
}

void PlaySound() {
    const auto samples = core.machine->Sound().Take();
    const size_t frames = samples.size() / 2;
    for (size_t done = 0; done < frames;) {
        const auto taken = player.audio(samples.data() + done * 2, frames - done);
        if (taken == 0) break;
        done += taken;
    }
}

// The drive has one place, whose disc is replaced.
bool SetEjected(bool ejected) {
    if (!core.machine) return false;
    if (ejected) {
        core.next_disc = core.machine->Info().medium;
        core.machine->OpenTray();
    } else {
        core.machine->CloseTray(std::move(core.next_disc));
    }
    return true;
}

bool ReplaceDisc(unsigned, const retro_game_info* info) {
    if (!info || !info->path) {
        core.next_disc = nullptr;
        return true;
    }
    auto disc = core.library ? core.library->LoadDisc(info->path) : nullptr;
    if (!disc) return false;
    core.next_disc = std::move(disc);
    return true;
}

retro_disk_control_callback drive{
    .set_eject_state = SetEjected,
    .get_eject_state = [] { return core.machine && core.machine->IsTrayOpen(); },
    .get_image_index = [] { return 0u; },
    .set_image_index = [](unsigned index) { return index == 0; },
    .get_num_images = [] { return 1u; },
    .replace_image_index = ReplaceDisc,
    .add_image_index = [] { return false; },
};

} // namespace

RETRO_API unsigned retro_api_version() { return RETRO_API_VERSION; }

RETRO_API void retro_set_environment(retro_environment_t callback) {
    player.environment = callback;
    static const retro_variable options[]{
        {region_option, "Console region; auto|NTSC-U|NTSC-J|PAL"},
        {nullptr, nullptr},
    };
    callback(RETRO_ENVIRONMENT_SET_VARIABLES, const_cast<retro_variable*>(options));
}
RETRO_API void retro_set_video_refresh(retro_video_refresh_t callback) { player.video = callback; }
RETRO_API void retro_set_audio_sample(retro_audio_sample_t) {}
RETRO_API void retro_set_audio_sample_batch(retro_audio_sample_batch_t callback) { player.audio = callback; }
RETRO_API void retro_set_input_poll(retro_input_poll_t callback) { player.poll = callback; }
RETRO_API void retro_set_input_state(retro_input_state_t callback) { player.state = callback; }

RETRO_API void retro_init() {
    retro_log_callback log{};
    if (player.environment(RETRO_ENVIRONMENT_GET_LOG_INTERFACE, &log)) player.log = log.log;
}
RETRO_API void retro_deinit() { core = {}; }

RETRO_API void retro_get_system_info(retro_system_info* info) {
    *info = {
        .library_name = "ares",
        .library_version = ARES_VERSION,
        .valid_extensions = "sfc|smc|swc|fig|md|gen|smd|bin|cue|chd|iso|zip",
        .need_fullpath = true,
        .block_extract = false,
    };
}

RETRO_API void retro_get_system_av_info(retro_system_av_info* info) {
    *info = {
        .geometry = Geometry(),
        .timing = {.fps = core.machine->Rate(), .sample_rate = Mixer::rate},
    };
}

RETRO_API void retro_set_controller_port_device(unsigned port, unsigned device) {
    if (core.machine) core.machine->Ports().Choose(port, device);
}

RETRO_API bool retro_load_game(const retro_game_info* info) {
    if (!info || !info->path) return false;
    auto format = RETRO_PIXEL_FORMAT_XRGB8888;
    if (!player.environment(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &format)) return false;

    std::string error;
    core.library = std::make_unique<GameLibrary>(SystemFolder(), ChosenRegion());
    auto game = core.library->Load(info->path, error);
    if (!game) {
        Log(RETRO_LOG_ERROR, error);
        return false;
    }
    Log(RETRO_LOG_INFO, std::string{"Starting "} + (const char*)game->system);
    const bool has_drive = game->console == Console::MegaCD;
    core.machine = Machine::Make(std::move(game));
    if (!core.machine) return false;
    if (has_drive) player.environment(RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE, &drive);
    return true;
}
RETRO_API bool retro_load_game_special(unsigned, const retro_game_info*, size_t) { return false; }
RETRO_API void retro_unload_game() { core = {}; }

RETRO_API void retro_run() {
    player.poll();
    core.machine->Run(player.state);
    ShowPicture();
    PlaySound();
}
RETRO_API void retro_reset() { core.machine->Reset(); }
RETRO_API unsigned retro_get_region() {
    return core.machine && core.machine->IsPAL() ? RETRO_REGION_PAL : RETRO_REGION_NTSC;
}

RETRO_API size_t retro_serialize_size() {
    if (!core.machine) return 0;
    if (core.state_size == 0) core.state_size = core.machine->SaveState().size();
    return core.state_size;
}
RETRO_API bool retro_serialize(void* data, size_t size) {
    if (!core.machine) return false;
    const auto state = core.machine->SaveState();
    if (state.size() > size) return false;
    std::memcpy(data, state.data(), state.size());
    return true;
}
RETRO_API bool retro_unserialize(const void* data, size_t size) {
    return core.machine && core.machine->LoadState({static_cast<const uint8_t*>(data), size});
}

RETRO_API void* retro_get_memory_data(unsigned id) {
    const auto memory = core.machine ? core.machine->Memory(id) : std::span<uint8_t>{};
    return memory.empty() ? nullptr : memory.data();
}
RETRO_API size_t retro_get_memory_size(unsigned id) {
    return core.machine ? core.machine->Memory(id).size() : 0;
}

RETRO_API void retro_cheat_reset() {}
RETRO_API void retro_cheat_set(unsigned, bool, const char*) {}
