// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: GPL-2.0-or-later

// A libretro core that runs shadPS4 beside the player. shadPS4 has to be a
// process of its own: it is x86_64 code under Rosetta and keeps the PS4's
// memory at fixed addresses. The two share memory, laid out in link_layout.h.

#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include <dlfcn.h>
#include <fcntl.h>
#include <spawn.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#include "libretro.h"
#include "omniemu/link_layout.h"

extern char** environ;

namespace {

namespace fs = std::filesystem;
using namespace OmniEmu;

constexpr double FrameRate = 60.0;
constexpr uint32_t SamplesPerFrame = SampleRate / 60;
constexpr const char* LibrariesFolder = "shadps4_libretro_libs";

struct Frontend {
    retro_environment_t environment{};
    retro_video_refresh_t video{};
    retro_audio_sample_batch_t audio{};
    retro_input_poll_t poll{};
    retro_input_state_t input{};
    retro_log_printf_t log{};
    retro_set_rumble_state_t rumble{};
};
Frontend frontend;

void Log(retro_log_level level, const char* format, ...) {
    char text[1024];
    va_list arguments;
    va_start(arguments, format);
    std::vsnprintf(text, sizeof(text), format, arguments);
    va_end(arguments);
    if (frontend.log) {
        frontend.log(level, "[shadPS4] %s\n", text);
    } else {
        std::fprintf(stderr, "[shadPS4] %s\n", text);
    }
}

/// What the user can choose: the first value of each is the usual one.
constexpr const char* ReadbacksOption = "shadps4_readbacks";
constexpr const char* UpscalingOption = "shadps4_upscaling";
constexpr const char* ShaderCacheOption = "shadps4_shader_cache";
constexpr std::array<retro_variable, 4> Options{{
    {ReadbacksOption, "GPU readbacks (restart); disabled|relaxed|precise"},
    {UpscalingOption, "FSR upscaling (restart); disabled|enabled"},
    {ShaderCacheOption, "Shader cache (restart); enabled|disabled"},
    {nullptr, nullptr},
}};

std::string Option(const char* key) {
    retro_variable variable{key, nullptr};
    const bool is_known = frontend.environment(RETRO_ENVIRONMENT_GET_VARIABLE, &variable);
    return is_known && variable.value ? variable.value : "";
}

Settings ChosenSettings() {
    const std::string readbacks = Option(ReadbacksOption);
    return {
        .readbacks = readbacks == "precise" ? 2u : readbacks == "relaxed" ? 1u : 0u,
        .upscaling = Option(UpscalingOption) == "enabled",
        .shader_cache = Option(ShaderCacheOption) != "disabled",
    };
}

/// The folder a frontend directory query answers with.
fs::path Directory(unsigned query) {
    const char* path = nullptr;
    return frontend.environment(query, &path) && path ? fs::path(path) : fs::path();
}

/// Memory in a file nobody but this user can open. shadPS4 deletes the file
/// once it has opened it; this does when shadPS4 never came to that.
class SharedLink {
public:
    static std::unique_ptr<SharedLink> Make() {
        std::string path = fs::temp_directory_path() / "omniemu-ps4-XXXXXX";
        const int file = mkstemp(path.data());
        if (file < 0) {
            return nullptr;
        }
        void* memory = MAP_FAILED;
        if (ftruncate(file, sizeof(Link)) == 0) {
            memory = mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
        }
        close(file);
        if (memory == MAP_FAILED) {
            unlink(path.c_str());
            return nullptr;
        }
        return std::unique_ptr<SharedLink>(new SharedLink(path, static_cast<Link*>(memory)));
    }

    ~SharedLink() {
        munmap(link, sizeof(Link));
        unlink(path.c_str());
    }

    const std::string path;
    Link* const link;

private:
    // The file starts as zeros, so only what is not zero is set.
    SharedLink(std::string path_, Link* link_) : path{std::move(path_)}, link{link_} {
        for (auto& pad : link->pads) {
            for (int axis = 0; axis < 4; ++axis) {
                pad.axes[axis] = 128;
            }
        }
        link->picture.waiting = 2;
        link->version = LinkVersion;
        link->player = getpid();
        link->magic = LinkMagic;
    }
};

/// shadPS4, running one game.
class Emulator {
public:
    static std::unique_ptr<Emulator> Start(const fs::path& program, const fs::path& game,
                                           const fs::path& home, const std::string& link) {
        std::vector<std::string> words{program.string(), "--fullscreen", "false", "-g", game.string()};
        std::vector<char*> arguments;
        for (auto& word : words) {
            arguments.push_back(word.data());
        }
        arguments.push_back(nullptr);

        std::vector<std::string> variables;
        for (char** variable = environ; *variable; ++variable) {
            variables.emplace_back(*variable);
        }
        variables.push_back(std::string(LinkVariable) + "=" + link);
        std::vector<char*> environment;
        for (auto& variable : variables) {
            environment.push_back(variable.data());
        }
        environment.push_back(nullptr);

        const std::string output = home / "output.log";
        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        // It keeps its files in a folder "user" of the working directory.
        posix_spawn_file_actions_addchdir(&actions, home.c_str());
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, output.c_str(),
                                         O_WRONLY | O_CREAT | O_TRUNC, 0600);
        posix_spawn_file_actions_adddup2(&actions, STDOUT_FILENO, STDERR_FILENO);
        posix_spawnattr_t attributes;
        posix_spawnattr_init(&attributes);
        posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);

        pid_t process = 0;
        const int error = posix_spawn(&process, program.c_str(), &actions, &attributes,
                                      arguments.data(), environment.data());
        posix_spawnattr_destroy(&attributes);
        posix_spawn_file_actions_destroy(&actions);
        if (error != 0) {
            Log(RETRO_LOG_ERROR, "cannot start %s: %s", program.c_str(), std::strerror(error));
            return nullptr;
        }
        return std::unique_ptr<Emulator>(new Emulator(process));
    }

    /// Only for one that was told to quit: gives it time to, then ends it.
    ~Emulator() {
        for (int i = 0; i < 300 && IsRunning(); ++i) {
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        }
        if (IsRunning()) {
            kill(process, SIGKILL);
            waitpid(process, nullptr, 0);
        }
    }

    bool IsRunning() {
        if (process == 0) {
            return false;
        }
        int status = 0;
        const pid_t ended = waitpid(process, &status, WNOHANG);
        if (ended == 0 || (ended < 0 && errno == EINTR)) {
            return true;
        }
        Log(RETRO_LOG_INFO, "ended, %s %d", WIFSIGNALED(status) ? "signal" : "code",
            WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status));
        process = 0;
        return false;
    }

private:
    explicit Emulator(pid_t process_) : process{process_} {}

    pid_t process;
};

/// PS4 buttons by libretro's.
constexpr std::array<std::pair<unsigned, uint32_t>, 14> Buttons{{
    {RETRO_DEVICE_ID_JOYPAD_B, 0x4000},     // cross
    {RETRO_DEVICE_ID_JOYPAD_A, 0x2000},     // circle
    {RETRO_DEVICE_ID_JOYPAD_Y, 0x8000},     // square
    {RETRO_DEVICE_ID_JOYPAD_X, 0x1000},     // triangle
    {RETRO_DEVICE_ID_JOYPAD_SELECT, 0x100000}, // touchpad
    {RETRO_DEVICE_ID_JOYPAD_START, 0x8},    // options
    {RETRO_DEVICE_ID_JOYPAD_UP, 0x10},
    {RETRO_DEVICE_ID_JOYPAD_RIGHT, 0x20},
    {RETRO_DEVICE_ID_JOYPAD_DOWN, 0x40},
    {RETRO_DEVICE_ID_JOYPAD_LEFT, 0x80},
    {RETRO_DEVICE_ID_JOYPAD_L, 0x400},
    {RETRO_DEVICE_ID_JOYPAD_R, 0x800},
    {RETRO_DEVICE_ID_JOYPAD_L3, 0x2},
    {RETRO_DEVICE_ID_JOYPAD_R3, 0x4},
}};

/// One game in the player.
class Session {
public:
    static std::unique_ptr<Session> Start(const fs::path& game) {
        const fs::path system = Directory(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY);
        const fs::path program = Program();
        if (system.empty() || program.empty()) {
            Log(RETRO_LOG_ERROR, "no system folder, or shadPS4 is not beside the core");
            return nullptr;
        }
        const fs::path home = system / "shadps4";
        std::error_code error;
        fs::create_directories(home / "user", error);
        if (error) {
            Log(RETRO_LOG_ERROR, "cannot make %s: %s", home.c_str(), error.message().c_str());
            return nullptr;
        }
        auto link = SharedLink::Make();
        if (!link) {
            return nullptr;
        }
        link->link->settings = ChosenSettings();
        auto emulator = Emulator::Start(program, game, home, link->path);
        if (!emulator) {
            return nullptr;
        }
        return std::unique_ptr<Session>(new Session(std::move(link), std::move(emulator)));
    }

    ~Session() {
        shared->link->should_quit = 1;
        emulator.reset();
    }

    void Run() {
        Link& link = *shared->link;
        frontend.poll();
        for (unsigned i = 0; i < PadCount; ++i) {
            SendPad(link.pads[i], i);
        }
        link.beat.fetch_add(1, std::memory_order_release);
        ShowPicture(link);
        PlaySound(link);
        if (!has_ended && !emulator->IsRunning()) {
            has_ended = true;
            frontend.environment(RETRO_ENVIRONMENT_SHUTDOWN, nullptr);
        }
    }

private:
    Session(std::unique_ptr<SharedLink> shared_, std::unique_ptr<Emulator> emulator_)
        : shared{std::move(shared_)}, emulator{std::move(emulator_)} {}

    /// shadPS4 in the folder beside this core.
    static fs::path Program() {
        Dl_info info{};
        if (!dladdr(reinterpret_cast<const void*>(&retro_run), &info) || !info.dli_fname) {
            return {};
        }
        const fs::path program =
            fs::absolute(info.dli_fname).parent_path() / LibrariesFolder / "shadps4";
        std::error_code error;
        return fs::exists(program, error) ? program : fs::path();
    }

    static uint32_t Stick(unsigned port, unsigned index, unsigned id) {
        const int value = frontend.input(port, RETRO_DEVICE_ANALOG, index, id);
        return static_cast<uint32_t>(std::clamp((value + 32768) >> 8, 0, 255));
    }

    /// A trigger's travel; all the way for a pad that has only a button.
    static uint32_t Trigger(unsigned port, unsigned id) {
        const int value =
            frontend.input(port, RETRO_DEVICE_ANALOG, RETRO_DEVICE_INDEX_ANALOG_BUTTON, id);
        if (value > 0) {
            return static_cast<uint32_t>(std::min(value >> 7, 255));
        }
        return frontend.input(port, RETRO_DEVICE_JOYPAD, 0, id) ? 255 : 0;
    }

    void SendPad(Pad& pad, unsigned port) {
        uint32_t buttons = 0;
        for (const auto& [id, bit] : Buttons) {
            if (frontend.input(port, RETRO_DEVICE_JOYPAD, 0, id)) {
                buttons |= bit;
            }
        }
        const std::array<uint32_t, 6> axes{
            Stick(port, RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_X),
            Stick(port, RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_Y),
            Stick(port, RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_X),
            Stick(port, RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_Y),
            Trigger(port, RETRO_DEVICE_ID_JOYPAD_L2),
            Trigger(port, RETRO_DEVICE_ID_JOYPAD_R2),
        };
        for (size_t i = 0; i < axes.size(); ++i) {
            pad.axes[i].store(axes[i], std::memory_order_release);
        }
        pad.buttons.store(buttons, std::memory_order_release);

        const uint32_t motors = pad.rumble.load(std::memory_order_acquire);
        if (frontend.rumble && motors != rumble[port]) {
            rumble[port] = motors;
            frontend.rumble(port, RETRO_RUMBLE_WEAK, static_cast<uint16_t>((motors & 0xFF) * 257));
            frontend.rumble(port, RETRO_RUMBLE_STRONG, static_cast<uint16_t>((motors >> 8) * 257));
        }
    }

    void ShowPicture(Link& link) {
        if (!link.picture.Take(reading)) {
            frontend.video(nullptr, MaxWidth, MaxHeight, MaxWidth * 4);
            return;
        }
        const Picture& picture = link.picture.pictures[reading];
        const uint32_t width = std::min(picture.width, MaxWidth);
        const uint32_t height = std::min(picture.height, MaxHeight);
        frontend.video(picture.pixels.data(), width, height, size_t{width} * 4);
    }

    void PlaySound(Link& link) {
        std::array<float, SamplesPerFrame * 2> mixed{};
        for (auto& port : link.audio) {
            if (!port.is_open.load(std::memory_order_acquire)) {
                continue;
            }
            const uint32_t count = std::min(port.Filled(), SamplesPerFrame);
            const uint32_t start = port.read.load(std::memory_order_relaxed);
            for (uint32_t i = 0; i < count; ++i) {
                const uint32_t place = ((start + i) % AudioCapacity) * 2;
                mixed[i * 2] += port.samples[place];
                mixed[i * 2 + 1] += port.samples[place + 1];
            }
            port.read.store(start + count, std::memory_order_release);
        }
        std::array<int16_t, SamplesPerFrame * 2> samples;
        std::ranges::transform(mixed, samples.begin(), [](float value) {
            return static_cast<int16_t>(std::clamp(value, -1.0f, 1.0f) * 32767.0f);
        });
        frontend.audio(samples.data(), SamplesPerFrame);
    }

    std::unique_ptr<SharedLink> shared;
    std::unique_ptr<Emulator> emulator;
    uint32_t reading{1};
    std::array<uint32_t, PadCount> rumble{};
    bool has_ended{};
};

std::unique_ptr<Session> session;

} // namespace

RETRO_API unsigned retro_api_version() { return RETRO_API_VERSION; }

RETRO_API void retro_set_environment(retro_environment_t callback) {
    frontend.environment = callback;
    callback(RETRO_ENVIRONMENT_SET_VARIABLES, const_cast<retro_variable*>(Options.data()));
}
RETRO_API void retro_set_video_refresh(retro_video_refresh_t callback) { frontend.video = callback; }
RETRO_API void retro_set_audio_sample(retro_audio_sample_t) {}
RETRO_API void retro_set_audio_sample_batch(retro_audio_sample_batch_t callback) {
    frontend.audio = callback;
}
RETRO_API void retro_set_input_poll(retro_input_poll_t callback) { frontend.poll = callback; }
RETRO_API void retro_set_input_state(retro_input_state_t callback) { frontend.input = callback; }

RETRO_API void retro_init() {
    retro_log_callback log{};
    if (frontend.environment(RETRO_ENVIRONMENT_GET_LOG_INTERFACE, &log)) {
        frontend.log = log.log;
    }
    retro_rumble_interface rumble{};
    if (frontend.environment(RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE, &rumble)) {
        frontend.rumble = rumble.set_rumble_state;
    }
}
RETRO_API void retro_deinit() { session.reset(); }

RETRO_API void retro_get_system_info(retro_system_info* info) {
    *info = {};
    info->library_name = "shadPS4";
    info->library_version = SHADPS4_VERSION;
    info->valid_extensions = "bin|elf";
    info->need_fullpath = true;
}

RETRO_API void retro_get_system_av_info(retro_system_av_info* info) {
    *info = {};
    info->geometry = {MaxWidth, MaxHeight, MaxWidth, MaxHeight, 16.0f / 9.0f};
    info->timing = {FrameRate, static_cast<double>(SampleRate)};
}

RETRO_API bool retro_load_game(const retro_game_info* game) {
    if (!game || !game->path) {
        return false;
    }
    auto format = RETRO_PIXEL_FORMAT_XRGB8888;
    if (!frontend.environment(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &format)) {
        return false;
    }
    session = Session::Start(fs::absolute(game->path));
    return session != nullptr;
}
RETRO_API void retro_unload_game() { session.reset(); }
RETRO_API void retro_run() {
    if (session) {
        session->Run();
    }
}

// shadPS4 cannot restart a game in place, or save its state.
RETRO_API void retro_reset() {}
RETRO_API size_t retro_serialize_size() { return 0; }
RETRO_API bool retro_serialize(void*, size_t) { return false; }
RETRO_API bool retro_unserialize(const void*, size_t) { return false; }
RETRO_API void retro_cheat_reset() {}
RETRO_API void retro_cheat_set(unsigned, bool, const char*) {}
RETRO_API void retro_set_controller_port_device(unsigned, unsigned) {}
RETRO_API bool retro_load_game_special(unsigned, const retro_game_info*, size_t) { return false; }
RETRO_API unsigned retro_get_region() { return RETRO_REGION_NTSC; }
RETRO_API void* retro_get_memory_data(unsigned) { return nullptr; }
RETRO_API size_t retro_get_memory_size(unsigned) { return 0; }
