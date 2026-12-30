// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

// A player without a window that runs a core as fast as it can. Each argument
// after the game is a command:
//   run=<frames>  device=<port>,<device>  pad=<port>,<buttons, in hex>
//   gun=<port>,<x>,<y>,<buttons, in hex>  with x and y from 0 to 1, and a bit
//                 for each libretro light gun id
//   option=<key>,<value>    before the game starts, wherever it is
//   picture=<file.ppm>  sound=<file.raw>  memory=<file>  fill=<file>
//   state  restore  resave  keep=<file>  reset  check
//   open  disc=<file>  close
// `memory` writes the game's saves, `fill` reads them. `keep` writes the
// last state. `check` tells a number
// for the picture and all the console has in it.
// Usage: player <core> <system folder> <game> <command>...

#include <algorithm>
#include <chrono>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <map>
#include <sstream>
#include <string>
#include <vector>

#include <dlfcn.h>

#include <libretro.h>

namespace {

struct Gun { int x{}, y{}; unsigned buttons{}; };

std::string system_folder;
std::map<std::string, std::string> options;
std::vector<uint32_t> pixels;
unsigned width{}, height{};
std::vector<int16_t> sound;
std::map<unsigned, unsigned> pads;
std::map<unsigned, Gun> guns;
retro_disk_control_callback drive{};

void Log(retro_log_level, const char* format, ...) {
    va_list arguments;
    va_start(arguments, format);
    std::vprintf(format, arguments);
    va_end(arguments);
}

bool Environment(unsigned command, void* data) {
    switch (command) {
    case RETRO_ENVIRONMENT_GET_LOG_INTERFACE: static_cast<retro_log_callback*>(data)->log = Log; return true;
    case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        *static_cast<const char**>(data) = system_folder.c_str();
        return true;
    case RETRO_ENVIRONMENT_GET_VARIABLE: {
        auto* variable = static_cast<retro_variable*>(data);
        const auto option = options.find(variable->key);
        variable->value = option == options.end() ? nullptr : option->second.c_str();
        return option != options.end();
    }
    case RETRO_ENVIRONMENT_SET_GEOMETRY: {
        const auto* geometry = static_cast<retro_game_geometry*>(data);
        std::printf("geometry %ux%u %.3f\n", geometry->base_width, geometry->base_height, geometry->aspect_ratio);
        return true;
    }
    case RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE:
        drive = *static_cast<retro_disk_control_callback*>(data);
        return true;
    case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
        return *static_cast<retro_pixel_format*>(data) == RETRO_PIXEL_FORMAT_XRGB8888;
    case RETRO_ENVIRONMENT_SET_VARIABLES: return true;
    default: return false;
    }
}

void Video(const void* data, unsigned w, unsigned h, size_t pitch) {
    if (!data) return;
    width = w;
    height = h;
    pixels.resize(size_t{w} * h);
    for (unsigned y = 0; y < h; y++) {
        std::memcpy(&pixels[size_t{y} * w], static_cast<const char*>(data) + y * pitch, size_t{w} * 4);
    }
}

size_t Audio(const int16_t* data, size_t frames) {
    sound.insert(sound.end(), data, data + frames * 2);
    return frames;
}

int16_t Input(unsigned port, unsigned device, unsigned, unsigned id) {
    if (device == RETRO_DEVICE_JOYPAD) return pads[port] >> id & 1;
    if (device == RETRO_DEVICE_LIGHTGUN) {
        const auto& gun = guns[port];
        if (id == RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X) return gun.x;
        if (id == RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y) return gun.y;
        return gun.buttons >> id & 1;
    }
    return 0;
}

uint64_t Hash(const void* data, size_t size, uint64_t hash = 14695981039346656037u) {
    for (size_t i = 0; i < size; i++) hash = (hash ^ static_cast<const uint8_t*>(data)[i]) * 1099511628211u;
    return hash;
}

void* core;
template<typename Function> Function* Find(const char* name) {
    auto* found = reinterpret_cast<Function*>(dlsym(core, name));
    if (!found) std::printf("the core has no %s\n", name), std::exit(2);
    return found;
}

std::vector<uint8_t> SaveState() {
    std::vector<uint8_t> state(Find<size_t()>("retro_serialize_size")());
    if (!Find<bool(void*, size_t)>("retro_serialize")(state.data(), state.size())) state.clear();
    return state;
}

using Clock = std::chrono::steady_clock;
double Since(Clock::time_point start) { return std::chrono::duration<double, std::milli>(Clock::now() - start).count(); }

void Run(unsigned frames) {
    auto* run = Find<void()>("retro_run");
    std::vector<double> times;
    const auto heard = sound.size();
    for (unsigned i = 0; i < frames; i++) {
        const auto start = Clock::now();
        run();
        times.push_back(Since(start));
    }
    if (times.empty()) return;
    double sum = 0, level = 0;
    for (auto time : times) sum += time;
    for (auto i = heard; i < sound.size(); i++) level += std::abs(sound[i]);
    std::sort(times.begin(), times.end());
    std::printf("ran %u, %.2f ms each, 99 of 100 under %.2f, slowest %.2f; %ux%u; %zu sound frames, level %.0f\n",
                frames, sum / frames, times[times.size() * 99 / 100], times.back(), width, height,
                (sound.size() - heard) / 2, level / std::max<size_t>(1, sound.size() - heard));
}

void Obey(const std::string& command, const std::string& rest) {
    static std::vector<uint8_t> state;
    std::istringstream words(rest);
    const auto comma = [&] { words.ignore(1, ','); };
    unsigned port{};
    if (command == "run") {
        Run(std::stoul(rest));
    } else if (command == "device") {
        unsigned device{};
        words >> port; comma(); words >> device;
        Find<void(unsigned, unsigned)>("retro_set_controller_port_device")(port, device);
    } else if (command == "pad") {
        words >> port; comma(); words >> std::hex >> pads[port];
    } else if (command == "gun") {
        double x{}, y{};
        words >> port; comma(); words >> x; comma(); words >> y; comma();
        words >> std::hex >> guns[port].buttons;
        guns[port].x = static_cast<int>(x * 65534 - 32767);
        guns[port].y = static_cast<int>(y * 65534 - 32767);
    } else if (command == "picture") {
        std::ofstream file(rest, std::ios::binary);
        file << "P6 " << width << ' ' << height << " 255\n";
        for (auto pixel : pixels) file.put(char(pixel >> 16)).put(char(pixel >> 8)).put(char(pixel));
    } else if (command == "sound") {
        std::ofstream(rest, std::ios::binary).write(reinterpret_cast<char*>(sound.data()), sound.size() * 2);
    } else if (command == "memory" || command == "fill") {
        auto* data = static_cast<char*>(Find<void*(unsigned)>("retro_get_memory_data")(RETRO_MEMORY_SAVE_RAM));
        const auto size = Find<size_t(unsigned)>("retro_get_memory_size")(RETRO_MEMORY_SAVE_RAM);
        std::printf("saves %zu bytes, %016llx\n", size, data ? Hash(data, size) : 0);
        if (command == "memory") std::ofstream(rest, std::ios::binary).write(data, data ? size : 0);
        else std::ifstream(rest, std::ios::binary).read(data, data ? size : 0);
    } else if (command == "state" || command == "resave") {
        const auto start = Clock::now();
        auto now = SaveState();
        std::printf("state %zu bytes in %.2f ms%s\n", now.size(), Since(start),
                    command == "state" ? "" : now == state ? ", as before" : ", DIFFERENT");
        for (size_t i = 0, told = 0; command == "resave" && i < std::min(now.size(), state.size()) && told < 12; i++) {
            if (now[i] != state[i]) std::printf("  at %zu: %02x, was %02x\n", i, now[i], state[i]), told++;
        }
        if (command == "state") state = std::move(now);
    } else if (command == "keep") {
        std::ofstream(rest, std::ios::binary).write(reinterpret_cast<char*>(state.data()), state.size());
    } else if (command == "restore") {
        const auto start = Clock::now();
        const bool done = Find<bool(const void*, size_t)>("retro_unserialize")(state.data(), state.size());
        std::printf("restored %d in %.2f ms\n", done, Since(start));
    } else if (command == "reset") {
        Find<void()>("retro_reset")();
    } else if (command == "check") {
        const auto now = SaveState();
        std::printf("check picture %016llx state %016llx\n", Hash(pixels.data(), pixels.size() * 4),
                    Hash(now.data(), now.size()));
    } else if (command == "open" || command == "close") {
        drive.set_eject_state(command == "open");
    } else if (command == "disc") {
        const retro_game_info disc{rest.c_str(), nullptr, 0, nullptr};
        std::printf("disc %d\n", drive.replace_image_index(0, &disc));
    }
    std::fflush(stdout);
}

} // namespace

int main(int count, char** words) {
    if (count < 4) return std::fputs("usage: player <core> <system folder> <game> <command>...\n", stderr), 64;
    system_folder = words[2];
    std::vector<std::pair<std::string, std::string>> commands;
    for (int i = 4; i < count; i++) {
        const std::string word = words[i];
        const auto equals = word.find('=');
        const auto name = word.substr(0, equals), rest = equals == word.npos ? "" : word.substr(equals + 1);
        const auto comma = rest.find(',');
        if (name == "option") options[rest.substr(0, comma)] = rest.substr(comma + 1);
        else commands.emplace_back(name, rest);
    }
    core = dlopen(words[1], RTLD_NOW | RTLD_LOCAL);
    if (!core) return std::printf("cannot open the core: %s\n", dlerror()), 2;
    Find<void(retro_environment_t)>("retro_set_environment")(Environment);
    Find<void(retro_video_refresh_t)>("retro_set_video_refresh")(Video);
    Find<void(retro_audio_sample_batch_t)>("retro_set_audio_sample_batch")(Audio);
    Find<void(retro_input_poll_t)>("retro_set_input_poll")([] {});
    Find<void(retro_input_state_t)>("retro_set_input_state")(Input);
    Find<void()>("retro_init")();
    const retro_game_info game{words[3], nullptr, 0, nullptr};
    const auto start = Clock::now();
    const bool is_loaded = Find<bool(const retro_game_info*)>("retro_load_game")(&game);
    std::printf("loaded %d in %.0f ms\n", is_loaded, Since(start));
    if (is_loaded) {
        retro_system_av_info info{};
        Find<void(retro_system_av_info*)>("retro_get_system_av_info")(&info);
        std::printf("plays %ux%u up to %ux%u at %.4f\n", info.geometry.base_width, info.geometry.base_height,
                    info.geometry.max_width, info.geometry.max_height, info.timing.fps);
        for (const auto& [command, rest] : commands) Obey(command, rest);
        Find<void()>("retro_unload_game")();
    }
    Find<void()>("retro_deinit")();
    return is_loaded ? 0 : 1;
}
