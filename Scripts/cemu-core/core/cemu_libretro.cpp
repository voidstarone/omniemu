// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// A libretro core that runs Cemu beside the player. Cemu is a process of its
// own: it reserves 4 GB for the console's memory, and ends its process when a
// game fails. The two share memory, laid out in link_layout.h.

#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <csignal>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <memory>
#include <optional>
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

using TVPicture = TVExchange::PictureType;
using GamePadPicture = GamePadExchange::PictureType;

constexpr double FrameRate = 60.0;
constexpr uint32_t SamplesPerFrame = SampleRate / 60;
constexpr const char* LibrariesFolder = "cemu_libretro_libs";
constexpr std::chrono::seconds LongestStart{60};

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
    char text[2048];
    va_list arguments;
    va_start(arguments, format);
    std::vsnprintf(text, sizeof(text), format, arguments);
    va_end(arguments);
    if (frontend.log) {
        frontend.log(level, "[Cemu] %s\n", text);
    } else {
        std::fprintf(stderr, "[Cemu] %s\n", text);
    }
}

/// What the user can choose: the first value of each is the usual one.
constexpr const char* ScreenOption = "cemu_screen";
constexpr const char* SoundOption = "cemu_sound";
constexpr const char* LanguageOption = "cemu_language";
constexpr const char* AsyncShadersOption = "cemu_async_shaders";
constexpr std::array<retro_variable, 5> Options{{
    {ScreenOption, "Screen; tv|gamepad|both"},
    {SoundOption, "Sound; tv|gamepad|both"},
    {LanguageOption, "Console language (restart); english|japanese|french|german|italian|spanish|"
                     "chinese|korean|dutch|portuguese|russian|taiwanese"},
    {AsyncShadersOption, "Compile shaders in the background (restart); enabled|disabled"},
    {nullptr, nullptr},
}};

std::string Option(const char* key) {
    retro_variable variable{key, nullptr};
    const bool is_known = frontend.environment(RETRO_ENVIRONMENT_GET_VARIABLE, &variable);
    return is_known && variable.value ? variable.value : "";
}

/// One of the console's screens, or both.
uint32_t ChosenScreens(const char* option) {
    const std::string value = Option(option);
    return value == "both" ? ScreenTV | ScreenGamePad : value == "gamepad" ? ScreenGamePad : ScreenTV;
}

/// Cemu's number of the console's language.
uint32_t ChosenLanguage() {
    constexpr std::array Names{"japanese", "english", "french",     "german",  "italian", "spanish",
                               "chinese",  "korean",  "dutch",      "portuguese", "russian", "taiwanese"};
    const auto name = std::ranges::find(Names, Option(LanguageOption));
    return name == Names.end() ? 1 : static_cast<uint32_t>(name - Names.begin());
}

Settings ChosenSettings() {
    return {
        .language = ChosenLanguage(),
        .async_shaders = Option(AsyncShadersOption) != "disabled",
    };
}

/// The folder a frontend directory query answers with.
fs::path Directory(unsigned query) {
    const char* path = nullptr;
    return frontend.environment(query, &path) && path ? fs::path(path) : fs::path();
}

/// Memory in a file nobody but this user can open. Cemu deletes the file once
/// it has opened it; this does when Cemu never came to that.
class SharedLink {
public:
    static std::unique_ptr<SharedLink> Make() {
        std::string path = fs::temp_directory_path() / "omniemu-wiiu-XXXXXX";
        const int file = mkstemp(path.data());
        if (file < 0) {
            Log(RETRO_LOG_ERROR, "cannot make %s: %s", path.c_str(), std::strerror(errno));
            return nullptr;
        }
        void* memory = MAP_FAILED;
        if (ftruncate(file, sizeof(Link)) == 0) {
            memory = mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
        }
        close(file);
        if (memory == MAP_FAILED) {
            Log(RETRO_LOG_ERROR, "cannot share memory: %s", std::strerror(errno));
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
    // The file starts as zeros, so only what is not zero is set. The writers
    // begin with picture 0 and the readers with picture 1.
    SharedLink(std::string path_, Link* link_) : path{std::move(path_)}, link{link_} {
        link->tv_picture.waiting = 2;
        link->gamepad_picture.waiting = 2;
        link->version = LinkVersion;
        link->player = getpid();
        link->magic = LinkMagic;
    }
};

/// Where Cemu finds and keeps its files.
struct Folders {
    /// Its settings, keys, caches and log.
    fs::path home;
    /// The console's own storage: saves, and installed updates and add-ons.
    fs::path storage;

    static std::optional<Folders> Make() {
        const fs::path system = Directory(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY);
        if (system.empty()) {
            Log(RETRO_LOG_ERROR, "the player has no system folder");
            return {};
        }
        const fs::path saves = Directory(RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY);
        const Folders folders{fs::absolute(system) / "cemu",
                              fs::absolute(saves.empty() ? system : saves) / "cemu" / "mlc01"};
        for (const auto& folder : {folders.home, folders.storage}) {
            std::error_code error;
            fs::create_directories(folder, error);
            if (error) {
                Log(RETRO_LOG_ERROR, "cannot make %s: %s", folder.c_str(), error.message().c_str());
                return {};
            }
        }
        return folders;
    }
};

/// Cemu, running one game.
class Emulator {
public:
    static std::unique_ptr<Emulator> Start(const fs::path& program, const fs::path& game,
                                           const Folders& folders, const std::string& link) {
        std::vector<std::string> words{program.string(), "--mlc", folders.storage.string(), "--game",
                                       game.string()};
        std::vector<std::string> variables{std::string(LinkVariable) + "=" + link};
        for (char** variable = environ; *variable; ++variable) {
            variables.emplace_back(*variable);
        }
        const std::vector<char*> arguments = Pointers(words);
        const std::vector<char*> environment = Pointers(variables);

        const std::string output = folders.home / "output.log";
        posix_spawn_file_actions_t actions;
        posix_spawn_file_actions_init(&actions);
        // It keeps its files in the working directory.
        posix_spawn_file_actions_addchdir_np(&actions, folders.home.c_str());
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
            Log(RETRO_LOG_WARN, "did not end by itself");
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

    static std::vector<char*> Pointers(std::vector<std::string>& strings) {
        std::vector<char*> pointers;
        for (auto& string : strings) {
            pointers.push_back(string.data());
        }
        pointers.push_back(nullptr);
        return pointers;
    }

    pid_t process;
};

/// Reads one screen's sound at the player's pace. Cemu's clock and the
/// player's never agree entirely, so it is stretched or squeezed by up to half
/// a percent, which nobody hears.
class SoundReader {
public:
    explicit SoundReader(AudioOutput& output_) : output{output_} {}

    /// Adds one frame's sound to `mixed`, or passes over it.
    void Read(std::array<float, SamplesPerFrame * 2>& mixed, bool is_heard) {
        const uint32_t filled = output.Filled();
        if (filled > TooMuch) {
            output.read.fetch_add(filled - Enough, std::memory_order_release);
        }
        const uint32_t available = std::min(filled, filled > TooMuch ? Enough : TooMuch);
        // After running dry, waits for enough to go on without a stutter.
        is_flowing = is_flowing ? available > SamplesPerFrame + 8 : available >= Enough;
        if (!is_flowing) {
            return;
        }
        const double error = (double(available) - Enough) / Enough;
        const double step = 1.0 + std::clamp(error, -1.0, 1.0) * LargestStretch;
        const uint32_t start = output.read.load(std::memory_order_relaxed);
        for (uint32_t i = 0; i < SamplesPerFrame; ++i) {
            const double place = position + i * step;
            const auto index = static_cast<uint32_t>(place);
            const float part = static_cast<float>(place - index);
            for (uint32_t side = 0; is_heard && side < 2; ++side) {
                const float first = Sample(start + index, side);
                mixed[i * 2 + side] += first + (Sample(start + index + 1, side) - first) * part;
            }
        }
        const double end = position + SamplesPerFrame * step;
        position = end - std::floor(end);
        output.read.store(start + static_cast<uint32_t>(end), std::memory_order_release);
    }

private:
    /// Above the two blocks of 576 that Cemu itself likes to see waiting.
    static constexpr uint32_t Enough = 2240;
    static constexpr uint32_t TooMuch = Enough * 3;
    static constexpr double LargestStretch = 0.005;

    float Sample(uint32_t frame, uint32_t side) const {
        return output.samples[(frame % AudioCapacity) * 2 + side] / 32768.0f;
    }

    AudioOutput& output;
    double position{};
    bool is_flowing{};
};

struct Size {
    uint32_t width;
    uint32_t height;
};

/// The GamePad's screen within the picture the player shows.
struct Area {
    uint32_t x;
    uint32_t y;
    Size size;
};

/// Puts the chosen screens in the player's picture: the TV, the GamePad, or
/// the GamePad to the right of the TV.
class Display {
public:
    static constexpr Size Largest{TVPicture::Width + GamePadPicture::Width, TVPicture::Height};

    Display(TVExchange& tv_, GamePadExchange& gamepad_, uint32_t screens_)
        : tv{tv_}, gamepad{gamepad_}, screens{screens_} {}

    void Choose(uint32_t screens_) {
        has_changed |= screens != screens_;
        screens = screens_;
    }

    retro_game_geometry Geometry() const {
        const auto [width, height] = Shown();
        return {width, height, Largest.width, Largest.height, float(width) / float(height)};
    }

    void Show() {
        if (has_changed) {
            retro_game_geometry geometry = Geometry();
            frontend.environment(RETRO_ENVIRONMENT_SET_GEOMETRY, &geometry);
        }
        const bool has_new_tv = tv.Take(reading_tv);
        const bool has_new_gamepad = gamepad.Take(reading_gamepad);
        const bool is_new = has_changed || (has_new_tv && screens & ScreenTV) ||
                            (has_new_gamepad && screens & ScreenGamePad);
        has_changed = false;
        const auto [width, height] = Shown();
        frontend.video(is_new ? Pixels() : nullptr, width, height, size_t{width} * 4);
    }

    /// Where a finger is on the GamePad. While only the TV is shown, that
    /// stands for the GamePad: many games show the same on both.
    Touch Touched(int x, int y, bool is_down) const {
        const auto [width, height] = Shown();
        const Area area = GamePadArea();
        const double column = (x + 32767) / 65534.0 * width - area.x;
        const double row = (y + 32767) / 65534.0 * height - area.y;
        const double across = column / area.size.width;
        const double down = row / area.size.height;
        if (!is_down || across < 0 || across > 1 || down < 0 || down > 1) {
            return {0, 0, false};
        }
        return {static_cast<uint32_t>(across * Touch::Max), static_cast<uint32_t>(down * Touch::Max), true};
    }

private:
    static constexpr Size TVSize{TVPicture::Width, TVPicture::Height};
    static constexpr Size GamePadSize{GamePadPicture::Width, GamePadPicture::Height};
    static constexpr uint32_t Both = ScreenTV | ScreenGamePad;

    Size Shown() const {
        return screens == Both ? Largest : screens == ScreenGamePad ? GamePadSize : TVSize;
    }

    Area GamePadArea() const {
        if (screens == Both) {
            return {TVSize.width, (TVSize.height - GamePadSize.height) / 2, GamePadSize};
        }
        return {0, 0, Shown()};
    }

    const uint32_t* Pixels() {
        const auto& tv_pixels = tv.pictures[reading_tv].pixels;
        const auto& gamepad_pixels = gamepad.pictures[reading_gamepad].pixels;
        if (screens != Both) {
            return screens == ScreenGamePad ? gamepad_pixels.data() : tv_pixels.data();
        }
        joined.resize(size_t{Largest.width} * Largest.height);
        const Area area = GamePadArea();
        for (uint32_t row = 0; row < TVSize.height; ++row) {
            std::copy_n(&tv_pixels[size_t{row} * TVSize.width], TVSize.width,
                        &joined[size_t{row} * Largest.width]);
        }
        for (uint32_t row = 0; row < area.size.height; ++row) {
            std::copy_n(&gamepad_pixels[size_t{row} * area.size.width], area.size.width,
                        &joined[size_t{area.y + row} * Largest.width + area.x]);
        }
        return joined.data();
    }

    TVExchange& tv;
    GamePadExchange& gamepad;
    uint32_t screens;
    uint32_t reading_tv{1};
    uint32_t reading_gamepad{1};
    bool has_changed{};
    std::vector<uint32_t> joined;
};

/// Reads the player's pads into the link, and passes rumble back.
class Pads {
public:
    void Send(Link& link) {
        for (unsigned port = 0; port < PadCount; ++port) {
            SendPad(link.pads[port], port);
        }
    }

private:
    /// The console's buttons by libretro's, which sit in the same places.
    static constexpr std::array<std::pair<unsigned, PadButton>, PadButtonCount> Buttons{{
        {RETRO_DEVICE_ID_JOYPAD_A, PadA},       {RETRO_DEVICE_ID_JOYPAD_B, PadB},
        {RETRO_DEVICE_ID_JOYPAD_X, PadX},       {RETRO_DEVICE_ID_JOYPAD_Y, PadY},
        {RETRO_DEVICE_ID_JOYPAD_UP, PadUp},     {RETRO_DEVICE_ID_JOYPAD_DOWN, PadDown},
        {RETRO_DEVICE_ID_JOYPAD_LEFT, PadLeft}, {RETRO_DEVICE_ID_JOYPAD_RIGHT, PadRight},
        {RETRO_DEVICE_ID_JOYPAD_L, PadL},       {RETRO_DEVICE_ID_JOYPAD_R, PadR},
        {RETRO_DEVICE_ID_JOYPAD_L2, PadZL},     {RETRO_DEVICE_ID_JOYPAD_R2, PadZR},
        {RETRO_DEVICE_ID_JOYPAD_L3, PadStickL}, {RETRO_DEVICE_ID_JOYPAD_R3, PadStickR},
        {RETRO_DEVICE_ID_JOYPAD_START, PadPlus}, {RETRO_DEVICE_ID_JOYPAD_SELECT, PadMinus},
    }};

    static int Stick(unsigned port, unsigned index, unsigned id) {
        // Down is positive to libretro, and negative to Cemu.
        const int value = frontend.input(port, RETRO_DEVICE_ANALOG, index, id);
        return std::max(id == RETRO_DEVICE_ID_ANALOG_Y ? -value : value, -32767);
    }

    void SendPad(Pad& pad, unsigned port) {
        pad.sticks[0] = Stick(port, RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_X);
        pad.sticks[1] = Stick(port, RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_Y);
        pad.sticks[2] = Stick(port, RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_X);
        pad.sticks[3] = Stick(port, RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_Y);
        uint32_t buttons = 0;
        for (const auto& [id, button] : Buttons) {
            if (frontend.input(port, RETRO_DEVICE_JOYPAD, 0, id)) {
                buttons |= 1u << button;
            }
        }
        pad.buttons.store(buttons, std::memory_order_release);

        const bool rumbles = pad.rumbles.load(std::memory_order_acquire) != 0;
        if (frontend.rumble && rumbles != is_rumbling[port]) {
            is_rumbling[port] = rumbles;
            const uint16_t strength = rumbles ? 0xFFFF : 0;
            frontend.rumble(port, RETRO_RUMBLE_WEAK, strength);
            frontend.rumble(port, RETRO_RUMBLE_STRONG, strength);
        }
    }

    std::array<bool, PadCount> is_rumbling{};
};

/// One game in the player.
class Session {
public:
    static std::unique_ptr<Session> Start(const fs::path& game) {
        const fs::path program = Program();
        if (program.empty()) {
            Log(RETRO_LOG_ERROR, "%s/cemu is not beside the core", LibrariesFolder);
            return nullptr;
        }
        const auto folders = Folders::Make();
        auto shared = folders ? SharedLink::Make() : nullptr;
        if (!shared) {
            return nullptr;
        }
        shared->link->settings = ChosenSettings();
        shared->link->screens = ChosenScreens(ScreenOption);
        auto emulator = Emulator::Start(program, game, *folders, shared->path);
        if (!emulator) {
            return nullptr;
        }
        std::unique_ptr<Session> session{new Session(std::move(shared), std::move(emulator))};
        return session->WaitForGame() ? std::move(session) : nullptr;
    }

    ~Session() {
        shared->link->should_quit = 1;
        emulator.reset();
    }

    retro_game_geometry Geometry() const { return display.Geometry(); }

    void Run() {
        Link& link = *shared->link;
        ReadOptions(link);
        frontend.poll();
        pads.Send(link);
        SendTouch(link);
        link.beat.fetch_add(1, std::memory_order_release);
        display.Show();
        PlaySound();
        if (!has_ended && !emulator->IsRunning()) {
            has_ended = true;
            LogProblem();
            frontend.environment(RETRO_ENVIRONMENT_SHUTDOWN, nullptr);
        }
    }

private:
    Session(std::unique_ptr<SharedLink> shared_, std::unique_ptr<Emulator> emulator_)
        : shared{std::move(shared_)}, emulator{std::move(emulator_)},
          display{shared->link->tv_picture, shared->link->gamepad_picture, shared->link->screens},
          tv_sound{shared->link->tv_audio}, gamepad_sound{shared->link->gamepad_audio},
          heard{ChosenScreens(SoundOption)} {}

    /// Cemu in the folder beside this core.
    static fs::path Program() {
        Dl_info info{};
        if (!dladdr(reinterpret_cast<const void*>(&retro_run), &info) || !info.dli_fname) {
            return {};
        }
        const fs::path program =
            fs::absolute(info.dli_fname).parent_path() / LibrariesFolder / "cemu";
        std::error_code error;
        return fs::exists(program, error) ? program : fs::path();
    }

    /// Returns false when Cemu could not open the game. One that takes very
    /// long is left to go on.
    bool WaitForGame() {
        const auto deadline = std::chrono::steady_clock::now() + LongestStart;
        while (shared->link->stage == Stage::Starting && std::chrono::steady_clock::now() < deadline) {
            if (!emulator->IsRunning()) {
                break;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        }
        if (shared->link->stage != Stage::Failed && emulator->IsRunning()) {
            return true;
        }
        LogProblem();
        return false;
    }

    void LogProblem() const {
        if (shared->link->error[0] != 0) {
            Log(RETRO_LOG_ERROR, "%s", shared->link->error.data());
        }
    }

    void ReadOptions(Link& link) {
        bool has_new{};
        if (!frontend.environment(RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE, &has_new) || !has_new) {
            return;
        }
        const uint32_t screens = ChosenScreens(ScreenOption);
        link.screens = screens;
        display.Choose(screens);
        heard = ChosenScreens(SoundOption);
    }

    void SendTouch(Link& link) const {
        const auto read = [](unsigned id) { return frontend.input(0, RETRO_DEVICE_POINTER, 0, id); };
        const Touch touch = display.Touched(read(RETRO_DEVICE_ID_POINTER_X), read(RETRO_DEVICE_ID_POINTER_Y),
                                            read(RETRO_DEVICE_ID_POINTER_PRESSED) != 0);
        link.touch.store(touch.Packed(), std::memory_order_release);
    }

    void PlaySound() {
        std::array<float, SamplesPerFrame * 2> mixed{};
        // Cemu runs too fast when nobody reads one of the two.
        tv_sound.Read(mixed, heard & ScreenTV);
        gamepad_sound.Read(mixed, heard & ScreenGamePad);
        std::array<int16_t, SamplesPerFrame * 2> samples;
        std::ranges::transform(mixed, samples.begin(), [](float value) {
            return static_cast<int16_t>(std::clamp(value, -1.0f, 1.0f) * 32767.0f);
        });
        frontend.audio(samples.data(), SamplesPerFrame);
    }

    std::unique_ptr<SharedLink> shared;
    std::unique_ptr<Emulator> emulator;
    Display display;
    SoundReader tv_sound;
    SoundReader gamepad_sound;
    uint32_t heard;
    Pads pads;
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
    info->library_name = "Cemu";
    info->library_version = CEMU_VERSION;
    info->valid_extensions = "wua|wud|wux|wuhb|rpx|tmd";
    info->need_fullpath = true;
}

RETRO_API void retro_get_system_av_info(retro_system_av_info* info) {
    *info = {};
    if (session) {
        info->geometry = session->Geometry();
    }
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

// Cemu cannot restart a game in place, or save its state.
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
