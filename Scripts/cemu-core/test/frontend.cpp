// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// A player without a window, to try the core with. Reads commands from
// standard input, one a line, and answers on standard output:
//   run <frames>            plays at 60 a second
//   wait <seconds>          does nothing, as a paused player
//   pad <port> <bits>       holds libretro joypad buttons, as a bit mask
//   stick <port> <lx> <ly> <rx> <ry>
//   touch <x> <y> | untouch  libretro pointer coordinates
//   option <key> <value>
//   numbers tv|gamepad      the numbers pattern.c shows in that half
//   save <file.ppm>
//   status                  sizes, pictures, sound level and pitch
//   crash                   ends without a goodbye
// Usage: frontend <core> <system folder> <save folder> <game>

#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <map>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include <dlfcn.h>
#include <unistd.h>

#include "libretro.h"

namespace {

using Clock = std::chrono::steady_clock;

struct Picture {
    unsigned width{}, height{};
    std::vector<uint32_t> pixels;
};

struct PadState {
    unsigned buttons{};
    std::array<int, 4> sticks{};
};

std::string system_folder, save_folder;
std::map<std::string, std::string> options;
bool has_new_options{}, should_stop{};
Picture picture;
unsigned long new_pictures{}, repeated_pictures{};
std::vector<int16_t> sound;
std::array<PadState, 8> pads;
bool is_touching{};
int touch_x{}, touch_y{};
unsigned rumble_changes{}, rumble_strength{};

void Log(retro_log_level level, const char* format, ...) {
    va_list arguments;
    va_start(arguments, format);
    std::printf("log %d: ", level);
    std::vprintf(format, arguments);
    va_end(arguments);
    std::fflush(stdout);
}

bool SetRumble(unsigned, retro_rumble_effect, uint16_t strength) {
    ++rumble_changes;
    rumble_strength = strength;
    return true;
}

bool Environment(unsigned command, void* data) {
    switch (command) {
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
        static_cast<retro_log_callback*>(data)->log = Log;
        return true;
    case RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE:
        static_cast<retro_rumble_interface*>(data)->set_rumble_state = SetRumble;
        return true;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        *static_cast<const char**>(data) = system_folder.c_str();
        return true;
    case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
        *static_cast<const char**>(data) = save_folder.c_str();
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        auto* variable = static_cast<retro_variable*>(data);
        const auto option = options.find(variable->key);
        variable->value = option == options.end() ? nullptr : option->second.c_str();
        return option != options.end();
    }
    case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
        *static_cast<bool*>(data) = std::exchange(has_new_options, false);
        return true;
    case RETRO_ENVIRONMENT_SET_GEOMETRY: {
        const auto* geometry = static_cast<retro_game_geometry*>(data);
        std::printf("geometry %ux%u\n", geometry->base_width, geometry->base_height);
        return true;
    }
    case RETRO_ENVIRONMENT_SHUTDOWN:
        std::puts("shutdown");
        should_stop = true;
        return true;
    case RETRO_ENVIRONMENT_SET_VARIABLES:
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        return true;
    default:
        return false;
    }
}

void Video(const void* data, unsigned width, unsigned height, size_t pitch) {
    if (!data) {
        ++repeated_pictures;
        return;
    }
    ++new_pictures;
    picture.width = width;
    picture.height = height;
    picture.pixels.resize(size_t{width} * height);
    for (unsigned row = 0; row < height; ++row) {
        std::memcpy(&picture.pixels[size_t{row} * width], static_cast<const char*>(data) + row * pitch,
                    size_t{width} * 4);
    }
}

size_t Audio(const int16_t* data, size_t frames) {
    sound.insert(sound.end(), data, data + frames * 2);
    return frames;
}

int16_t Input(unsigned port, unsigned device, unsigned index, unsigned id) {
    if (port >= pads.size()) {
        return 0;
    }
    switch (device) {
    case RETRO_DEVICE_JOYPAD:
        return pads[port].buttons >> id & 1;
    case RETRO_DEVICE_ANALOG:
        return index < 2 ? pads[port].sticks[index * 2 + id] : 0;
    case RETRO_DEVICE_POINTER:
        return id == RETRO_DEVICE_ID_POINTER_X   ? touch_x
               : id == RETRO_DEVICE_ID_POINTER_Y ? touch_y
                                                 : is_touching;
    default:
        return 0;
    }
}

struct Core {
    explicit Core(const char* path) : handle{dlopen(path, RTLD_NOW | RTLD_LOCAL)} {
        if (!handle) {
            std::printf("cannot open the core: %s\n", dlerror());
            std::exit(2);
        }
    }
    template<typename Function>
    Function* Find(const char* name) const {
        return reinterpret_cast<Function*>(dlsym(handle, name));
    }
    void* handle;
};

/// The numbers of pattern.c, in the part of the picture that starts at `left`.
void PrintNumbers(bool is_gamepad) {
    const bool is_both = picture.width == 2774;
    const double left = is_both && is_gamepad ? 1920 : 0;
    const double top = is_both && is_gamepad ? 300 : 0;
    const double cell = is_gamepad ? 26.0 : 60.0;
    std::printf("numbers");
    for (int row = 0; row < 10; ++row) {
        uint32_t number = 0;
        for (int bit = 0; bit < 32; ++bit) {
            const auto x = static_cast<size_t>(left + (bit + 0.5) * cell);
            const auto y = static_cast<size_t>(top + (row + 0.5) * cell);
            const size_t place = y * picture.width + x;
            const bool is_bright =
                place < picture.pixels.size() && (picture.pixels[place] >> 8 & 0xFF) > 0x90;
            number = number << 1 | is_bright;
        }
        std::printf(" %08x", number);
    }
    std::puts("");
}

void PrintStatus() {
    double sum = 0;
    unsigned crossings = 0;
    unsigned silent = 0;
    for (size_t i = 0; i + 3 < sound.size(); i += 2) {
        sum += double(sound[i]) * sound[i];
        crossings += sound[i] < 0 && sound[i + 2] >= 0;
        silent += sound[i] == 0;
    }
    const double frames = std::max<double>(1, sound.size() / 2.0);
    std::printf("status %ux%u new %lu repeated %lu sound frames %.0f level %.0f pitch %.1f silent %u "
                "rumble changes %u strength %u\n",
                picture.width, picture.height, new_pictures, repeated_pictures, frames,
                std::sqrt(sum / frames), crossings / (frames / 48000), silent, rumble_changes,
                rumble_strength);
    new_pictures = repeated_pictures = 0;
    sound.clear();
}

void Save(const std::string& path) {
    std::ofstream file(path, std::ios::binary);
    file << "P6 " << picture.width << ' ' << picture.height << " 255\n";
    for (const uint32_t pixel : picture.pixels) {
        file.put(char(pixel >> 16)).put(char(pixel >> 8)).put(char(pixel));
    }
}

void Run(const Core& core, unsigned frames) {
    auto* run = core.Find<void()>("retro_run");
    auto next = Clock::now();
    double slowest = 0;
    for (unsigned i = 0; i < frames && !should_stop; ++i) {
        const auto start = Clock::now();
        run();
        slowest = std::max(slowest, std::chrono::duration<double, std::milli>(Clock::now() - start).count());
        next += std::chrono::nanoseconds(1'000'000'000 / 60);
        std::this_thread::sleep_until(next);
    }
    std::printf("ran, slowest frame %.2f ms\n", slowest);
}

void Obey(const Core& core, const std::string& line) {
    std::istringstream words(line);
    std::string command;
    words >> command;
    if (command == "run") {
        unsigned frames{};
        words >> frames;
        Run(core, frames);
    } else if (command == "wait") {
        double seconds{};
        words >> seconds;
        std::this_thread::sleep_for(std::chrono::duration<double>(seconds));
        std::puts("waited");
    } else if (command == "pad") {
        unsigned port{};
        words >> port;
        words >> std::hex >> pads.at(port).buttons;
    } else if (command == "stick") {
        unsigned port{};
        words >> port;
        for (int& axis : pads.at(port).sticks) {
            words >> axis;
        }
    } else if (command == "touch") {
        words >> touch_x >> touch_y;
        is_touching = true;
    } else if (command == "untouch") {
        is_touching = false;
    } else if (command == "option") {
        std::string key;
        words >> key >> options[key];
        has_new_options = true;
    } else if (command == "numbers") {
        std::string screen;
        words >> screen;
        PrintNumbers(screen == "gamepad");
    } else if (command == "save") {
        std::string path;
        words >> path;
        Save(path);
    } else if (command == "status") {
        PrintStatus();
    } else if (command == "crash") {
        raise(SIGKILL);
    }
    std::fflush(stdout);
}

} // namespace

int main(int count, char** words) {
    if (count != 5) {
        std::fputs("usage: frontend <core> <system folder> <save folder> <game>\n", stderr);
        return 64;
    }
    system_folder = words[2];
    save_folder = words[3];
    for (const char* option : {"cemu_screen", "cemu_sound", "cemu_language", "cemu_async_shaders"}) {
        if (const char* value = std::getenv(option)) {
            options[option] = value;
        }
    }
    const Core core(words[1]);
    core.Find<void(retro_environment_t)>("retro_set_environment")(Environment);
    core.Find<void(retro_video_refresh_t)>("retro_set_video_refresh")(Video);
    core.Find<void(retro_audio_sample_batch_t)>("retro_set_audio_sample_batch")(Audio);
    core.Find<void(retro_input_poll_t)>("retro_set_input_poll")([] {});
    core.Find<void(retro_input_state_t)>("retro_set_input_state")(Input);
    core.Find<void()>("retro_init")();

    retro_game_info game{words[4], nullptr, 0, nullptr};
    const auto start = Clock::now();
    const bool is_loaded = core.Find<bool(const retro_game_info*)>("retro_load_game")(&game);
    std::printf("loaded %d after %.2f s\n", is_loaded,
                std::chrono::duration<double>(Clock::now() - start).count());
    std::fflush(stdout);
    if (is_loaded) {
        retro_system_av_info info{};
        core.Find<void(retro_system_av_info*)>("retro_get_system_av_info")(&info);
        std::printf("plays %ux%u up to %ux%u at %.0f\n", info.geometry.base_width, info.geometry.base_height,
                    info.geometry.max_width, info.geometry.max_height, info.timing.fps);
        for (std::string line; !should_stop && std::getline(std::cin, line);) {
            Obey(core, line);
        }
        const auto end = Clock::now();
        core.Find<void()>("retro_unload_game")();
        std::printf("unloaded after %.2f s\n", std::chrono::duration<double>(Clock::now() - end).count());
    }
    core.Find<void()>("retro_deinit")();
    return is_loaded ? 0 : 1;
}
