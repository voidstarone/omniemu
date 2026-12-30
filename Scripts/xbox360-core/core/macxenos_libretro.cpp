// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

// A libretro core that runs macXenos beside the player. macXenos has to be a
// process of its own: it keeps the console's memory at fixed addresses, and
// ends without giving anything back. The two share memory, laid out in
// link_layout.h.

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <spawn.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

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
#include <utility>
#include <vector>

#include "libretro.h"
#include "xenia/omniemu/link_layout.h"

extern char** environ;

namespace {

namespace fs = std::filesystem;
using namespace omniemu;

constexpr double kFrameRate = 60.0;
constexpr uint32_t kSamplesPerFrame = kSampleRate / 60;
constexpr const char* kLibrariesFolder = "macxenos_libretro_libs";
constexpr const char* kProgramName = "macxenos";
// Apple's own, which only the user may bring.
constexpr const char* kConverterName = "libmetalirconverter.dylib";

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
    frontend.log(level, "[macXenos] %s\n", text);
  } else {
    std::fprintf(stderr, "[macXenos] %s\n", text);
  }
}

// What the user can choose: the first value of each is the usual one.
constexpr const char* kPictureOption = "macxenos_picture_size";
constexpr const char* kScaleOption = "macxenos_resolution_scale";
constexpr const char* kUpscalingOption = "macxenos_upscaling";
constexpr const char* kAntialiasingOption = "macxenos_antialiasing";
constexpr const char* kLanguageOption = "macxenos_language";
constexpr std::array<retro_variable, 6> kOptions{{
    {kPictureOption,
     "Picture size (restart); 1920x1080|1280x720|2560x1440|3840x2160"},
    {kScaleOption, "Internal resolution (restart); 1x|2x|3x"},
    {kUpscalingOption, "Upscaling (restart); metalfx|fsr|cas|bilinear"},
    {kAntialiasingOption, "Anti-aliasing (restart); none|fxaa|fxaa_extreme"},
    {kLanguageOption,
     "Console language (restart); English|Japanese|German|French|Spanish|"
     "Italian|Korean|Traditional Chinese|Portuguese|Polish|Russian|Swedish|"
     "Turkish|Norwegian|Dutch|Simplified Chinese"},
    {nullptr, nullptr},
}};

// The numbers the console has for the languages above.
constexpr std::array<std::pair<const char*, int>, 16> kLanguages{{
    {"English", 1},
    {"Japanese", 2},
    {"German", 3},
    {"French", 4},
    {"Spanish", 5},
    {"Italian", 6},
    {"Korean", 7},
    {"Traditional Chinese", 8},
    {"Portuguese", 9},
    {"Polish", 11},
    {"Russian", 12},
    {"Swedish", 13},
    {"Turkish", 14},
    {"Norwegian", 15},
    {"Dutch", 16},
    {"Simplified Chinese", 17},
}};

std::string Option(const char* key) {
  retro_variable variable{key, nullptr};
  const bool is_known =
      frontend.environment(RETRO_ENVIRONMENT_GET_VARIABLE, &variable);
  return is_known && variable.value ? variable.value : "";
}

struct PictureSize {
  unsigned width = 1920;
  unsigned height = 1080;
};

PictureSize ChosenPictureSize() {
  PictureSize size;
  if (std::sscanf(Option(kPictureOption).c_str(), "%ux%u", &size.width,
                  &size.height) != 2) {
    return {};
  }
  return {std::clamp(size.width, 640u, kMaxWidth),
          std::clamp(size.height, 360u, kMaxHeight)};
}

// The options as macXenos's own settings. Given on its command line, they win
// over its settings file and are not written to it.
std::vector<std::string> ChosenSettings() {
  const PictureSize size = ChosenPictureSize();
  std::vector<std::string> words{
      "--picture_width=" + std::to_string(size.width),
      "--picture_height=" + std::to_string(size.height),
  };
  const int scale = std::atoi(Option(kScaleOption).c_str());
  if (scale > 1) {
    words.push_back("--draw_resolution_scale_x=" + std::to_string(scale));
    words.push_back("--draw_resolution_scale_y=" + std::to_string(scale));
  }
  if (const std::string effect = Option(kUpscalingOption); !effect.empty()) {
    words.push_back("--postprocess_scaling_and_sharpening=" + effect);
  }
  if (const std::string effect = Option(kAntialiasingOption); !effect.empty()) {
    words.push_back("--postprocess_antialiasing=" + effect);
  }
  const std::string language = Option(kLanguageOption);
  for (const auto& [name, number] : kLanguages) {
    if (language == name) {
      words.push_back("--console_language=" + std::to_string(number));
    }
  }
  return words;
}

// The folder a frontend directory query answers with.
fs::path Directory(unsigned query) {
  const char* path = nullptr;
  return frontend.environment(query, &path) && path ? fs::path(path)
                                                    : fs::path();
}

struct Folders {
  // Settings, caches, logs, installed parts of games.
  fs::path storage;
  // Profiles, saved games, downloads.
  fs::path content;

  bool Make() const {
    for (const fs::path& folder : {storage, content}) {
      std::error_code error;
      fs::create_directories(folder, error);
      if (error) {
        Log(RETRO_LOG_ERROR, "cannot make %s: %s", folder.c_str(),
            error.message().c_str());
        return false;
      }
    }
    return true;
  }
};

// Memory in a file nobody but this user can open. macXenos deletes the file
// once it has opened it; this does when macXenos never came to that.
class SharedLink {
 public:
  static std::unique_ptr<SharedLink> Make() {
    std::string path = fs::temp_directory_path() / "omniemu-xbox360-XXXXXX";
    const int file = mkstemp(path.data());
    if (file < 0) {
      Log(RETRO_LOG_ERROR, "cannot make %s: %s", path.c_str(),
          std::strerror(errno));
      return nullptr;
    }
    void* memory = MAP_FAILED;
    if (ftruncate(file, sizeof(Link)) == 0) {
      memory = mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED,
                    file, 0);
    }
    close(file);
    if (memory == MAP_FAILED) {
      Log(RETRO_LOG_ERROR, "cannot share memory: %s", std::strerror(errno));
      unlink(path.c_str());
      return nullptr;
    }
    return std::unique_ptr<SharedLink>(
        new SharedLink(path, static_cast<Link*>(memory)));
  }

  ~SharedLink() {
    munmap(link, sizeof(Link));
    unlink(path.c_str());
  }

  const std::string path;
  Link* const link;

 private:
  // The file starts as zeros, so only what is not zero is set.
  SharedLink(std::string path_, Link* link_)
      : path(std::move(path_)), link(link_) {
    link->picture.waiting = 2;
    link->version = kLinkVersion;
    link->player = getpid();
    link->magic = kLinkMagic;
  }
};

// Words as posix_spawn wants them. They must outlive the result.
std::vector<char*> Pointers(std::vector<std::string>& words) {
  std::vector<char*> pointers;
  for (auto& word : words) {
    pointers.push_back(word.data());
  }
  pointers.push_back(nullptr);
  return pointers;
}

template <typename T>
struct Released {
  T value{};
  ~Released() {
    if (value) {
      CFRelease(value);
    }
  }
};

// Whether Apple signed it, and nobody changed it since: it runs as part of
// macXenos.
bool IsFromApple(const fs::path& library) {
  const std::string path = library.string();
  const Released<CFURLRef> url{CFURLCreateFromFileSystemRepresentation(
      nullptr, reinterpret_cast<const UInt8*>(path.data()),
      static_cast<CFIndex>(path.size()), false)};
  Released<SecStaticCodeRef> code;
  Released<SecRequirementRef> requirement;
  return url.value &&
         SecStaticCodeCreateWithPath(url.value, kSecCSDefaultFlags,
                                     &code.value) == errSecSuccess &&
         SecRequirementCreateWithString(CFSTR("anchor apple"),
                                        kSecCSDefaultFlags,
                                        &requirement.value) == errSecSuccess &&
         SecStaticCodeCheckValidity(code.value, kSecCSCheckAllArchitectures,
                                    requirement.value) == errSecSuccess;
}

// macXenos, running one game.
class Emulator {
 public:
  static std::unique_ptr<Emulator> Start(std::vector<std::string> words,
                                         const fs::path& home,
                                         const std::string& link) {
    std::vector<std::string> variables;
    for (char** variable = environ; *variable; ++variable) {
      variables.emplace_back(*variable);
    }
    variables.push_back(std::string(kLinkVariable) + "=" + link);
    // Where Apple's converter is.
    variables.push_back("DYLD_FALLBACK_LIBRARY_PATH=" + home.string());

    const std::string output = home / "output.log";
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addchdir_np(&actions, home.c_str());
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null",
                                     O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, output.c_str(),
                                     O_WRONLY | O_CREAT | O_TRUNC, 0600);
    posix_spawn_file_actions_adddup2(&actions, STDOUT_FILENO, STDERR_FILENO);
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);

    pid_t process = 0;
    const int error =
        posix_spawn(&process, words.front().c_str(), &actions, &attributes,
                    Pointers(words).data(), Pointers(variables).data());
    posix_spawnattr_destroy(&attributes);
    posix_spawn_file_actions_destroy(&actions);
    if (error != 0) {
      Log(RETRO_LOG_ERROR, "cannot start %s: %s", words.front().c_str(),
          std::strerror(error));
      return nullptr;
    }
    return std::unique_ptr<Emulator>(new Emulator(process));
  }

  // Only for one that was told to quit: gives it time to, then ends it.
  ~Emulator() {
    for (int i = 0; i < 500 && IsRunning(); ++i) {
      std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    if (IsRunning()) {
      Log(RETRO_LOG_WARN, "did not end in time");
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
  explicit Emulator(pid_t process_) : process(process_) {}

  pid_t process;
};

// Xbox 360 buttons by libretro's, by their place on the pad.
constexpr std::array<std::pair<unsigned, uint32_t>, 14> kButtons{{
    {RETRO_DEVICE_ID_JOYPAD_B, 0x1000},  // A
    {RETRO_DEVICE_ID_JOYPAD_A, 0x2000},  // B
    {RETRO_DEVICE_ID_JOYPAD_Y, 0x4000},  // X
    {RETRO_DEVICE_ID_JOYPAD_X, 0x8000},  // Y
    {RETRO_DEVICE_ID_JOYPAD_UP, 0x1},
    {RETRO_DEVICE_ID_JOYPAD_DOWN, 0x2},
    {RETRO_DEVICE_ID_JOYPAD_LEFT, 0x4},
    {RETRO_DEVICE_ID_JOYPAD_RIGHT, 0x8},
    {RETRO_DEVICE_ID_JOYPAD_START, 0x10},
    {RETRO_DEVICE_ID_JOYPAD_SELECT, 0x20},  // Back
    {RETRO_DEVICE_ID_JOYPAD_L3, 0x40},
    {RETRO_DEVICE_ID_JOYPAD_R3, 0x80},
    {RETRO_DEVICE_ID_JOYPAD_L, 0x100},  // LB
    {RETRO_DEVICE_ID_JOYPAD_R, 0x200},  // RB
}};

// One of the player's pads, as the game sees it.
class PadLink {
 public:
  PadLink(Pad& pad_, unsigned port_) : pad(pad_), port(port_) {}

  void Send() {
    uint32_t buttons = 0;
    for (const auto& [id, bit] : kButtons) {
      if (frontend.input(port, RETRO_DEVICE_JOYPAD, 0, id)) {
        buttons |= bit;
      }
    }
    // libretro's sticks are positive downwards.
    pad.sticks[0] =
        Stick(RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_X);
    pad.sticks[1] = Opposite(
        Stick(RETRO_DEVICE_INDEX_ANALOG_LEFT, RETRO_DEVICE_ID_ANALOG_Y));
    pad.sticks[2] =
        Stick(RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_X);
    pad.sticks[3] = Opposite(
        Stick(RETRO_DEVICE_INDEX_ANALOG_RIGHT, RETRO_DEVICE_ID_ANALOG_Y));
    pad.triggers[0] = Trigger(RETRO_DEVICE_ID_JOYPAD_L2);
    pad.triggers[1] = Trigger(RETRO_DEVICE_ID_JOYPAD_R2);
    pad.buttons.store(buttons, std::memory_order_release);
  }

  void Rumble() {
    const uint32_t motors = pad.rumble.load(std::memory_order_acquire);
    if (!frontend.rumble || motors == last_motors) {
      return;
    }
    last_motors = motors;
    frontend.rumble(port, RETRO_RUMBLE_STRONG,
                    static_cast<uint16_t>(motors & 0xFFFF));
    frontend.rumble(port, RETRO_RUMBLE_WEAK,
                    static_cast<uint16_t>(motors >> 16));
  }

 private:
  int32_t Stick(unsigned index, unsigned id) const {
    return frontend.input(port, RETRO_DEVICE_ANALOG, index, id);
  }

  static int32_t Opposite(int32_t value) { return std::min(-value, 32767); }

  // A trigger's travel; all the way for a pad that has only a button.
  uint32_t Trigger(unsigned id) const {
    const int value = frontend.input(port, RETRO_DEVICE_ANALOG,
                                     RETRO_DEVICE_INDEX_ANALOG_BUTTON, id);
    if (value > 0) {
      return static_cast<uint32_t>(std::min(value >> 7, 255));
    }
    return frontend.input(port, RETRO_DEVICE_JOYPAD, 0, id) ? 255 : 0;
  }

  Pad& pad;
  unsigned port;
  uint32_t last_motors{};
};

// One game in the player.
class Session {
 public:
  static std::unique_ptr<Session> Start(const fs::path& game) {
    const fs::path system = Directory(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY);
    const fs::path saves = Directory(RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY);
    const fs::path program = Program();
    if (system.empty() || program.empty()) {
      Log(RETRO_LOG_ERROR,
          "no system folder, or macXenos is not beside the core");
      return nullptr;
    }
    const Folders folders{
        .storage = fs::absolute(system) / "macxenos",
        .content = fs::absolute(saves.empty() ? system : saves) / "macxenos" /
                   "content",
    };
    if (!folders.Make()) {
      return nullptr;
    }
    if (!IsFromApple(folders.storage / kConverterName)) {
      Log(RETRO_LOG_ERROR,
          "Xbox 360 games need Apple's Metal Shader Converter, which OmniEmu "
          "may not include. Install it from Apple's developer site, then drag "
          "/usr/local/lib/%s onto OmniEmu's library",
          kConverterName);
      return nullptr;
    }
    auto link = SharedLink::Make();
    if (!link) {
      return nullptr;
    }
    std::vector<std::string> words{
        program.string(),
        "--storage_root=" + folders.storage.string(),
        "--content_root=" + folders.content.string(),
        "--log_file=" + (folders.storage / "macxenos.log").string(),
        "--log_to_stdout=false",
    };
    for (auto& word : ChosenSettings()) {
      words.push_back(std::move(word));
    }
    words.push_back("--target=" + game.string());
    auto emulator =
        Emulator::Start(std::move(words), folders.storage, link->path);
    if (!emulator) {
      return nullptr;
    }
    return std::unique_ptr<Session>(
        new Session(std::move(link), std::move(emulator)));
  }

  ~Session() {
    shared->link->should_quit = 1;
    emulator.reset();
  }

  void Run() {
    Link& link = *shared->link;
    frontend.poll();
    for (PadLink& pad : pads) {
      pad.Send();
      pad.Rumble();
    }
    link.beat.fetch_add(1, std::memory_order_release);
    ShowPicture(link);
    PlaySound(link);
    if (!has_ended && !emulator->IsRunning()) {
      has_ended = true;
      if (link.has_reason.load(std::memory_order_acquire)) {
        Log(RETRO_LOG_ERROR, "%s", link.reason.data());
      }
      frontend.environment(RETRO_ENVIRONMENT_SHUTDOWN, nullptr);
    }
  }

  const PictureSize size = ChosenPictureSize();

 private:
  Session(std::unique_ptr<SharedLink> shared_,
          std::unique_ptr<Emulator> emulator_)
      : shared(std::move(shared_)), emulator(std::move(emulator_)) {
    for (unsigned i = 0; i < kPadCount; ++i) {
      pads.emplace_back(shared->link->pads[i], i);
    }
  }

  // macXenos in the folder beside this core.
  static fs::path Program() {
    Dl_info info{};
    if (!dladdr(reinterpret_cast<const void*>(&retro_run), &info) ||
        !info.dli_fname) {
      return {};
    }
    const fs::path program = fs::absolute(info.dli_fname).parent_path() /
                             kLibrariesFolder / kProgramName;
    std::error_code error;
    return fs::exists(program, error) ? program : fs::path();
  }

  void ShowPicture(Link& link) {
    if (!link.picture.Take(reading)) {
      frontend.video(nullptr, size.width, size.height, size.width * 4);
      return;
    }
    const Picture& picture = link.picture.pictures[reading];
    const uint32_t width = std::min(picture.width, kMaxWidth);
    const uint32_t height = std::min(picture.height, kMaxHeight);
    frontend.video(picture.pixels.data(), width, height, size_t{width} * 4);
  }

  void PlaySound(Link& link) {
    std::array<float, kSamplesPerFrame * 2> mixed{};
    for (AudioPort& port : link.audio) {
      if (port.is_open.load(std::memory_order_acquire) && !port.is_paused) {
        Mix(port, mixed);
      }
    }
    std::array<int16_t, kSamplesPerFrame * 2> samples;
    std::ranges::transform(mixed, samples.begin(), [](float value) {
      return static_cast<int16_t>(std::clamp(value, -1.0f, 1.0f) * 32767.0f);
    });
    frontend.audio(samples.data(), kSamplesPerFrame);
  }

  static void Mix(AudioPort& port,
                  std::array<float, kSamplesPerFrame * 2>& mixed) {
    const uint32_t count = std::min(port.Filled(), kSamplesPerFrame);
    const uint32_t start = port.read.load(std::memory_order_relaxed);
    const float gain = port.gain;
    for (uint32_t i = 0; i < count; ++i) {
      const uint32_t place = ((start + i) % kAudioCapacity) * 2;
      mixed[i * 2] += port.samples[place] * gain;
      mixed[i * 2 + 1] += port.samples[place + 1] * gain;
    }
    port.read.store(start + count, std::memory_order_release);
  }

  std::unique_ptr<SharedLink> shared;
  std::unique_ptr<Emulator> emulator;
  std::vector<PadLink> pads;
  uint32_t reading{1};
  bool has_ended{};
};

std::unique_ptr<Session> session;

}  // namespace

RETRO_API unsigned retro_api_version() { return RETRO_API_VERSION; }

RETRO_API void retro_set_environment(retro_environment_t callback) {
  frontend.environment = callback;
  callback(RETRO_ENVIRONMENT_SET_VARIABLES,
           const_cast<retro_variable*>(kOptions.data()));
}
RETRO_API void retro_set_video_refresh(retro_video_refresh_t callback) {
  frontend.video = callback;
}
RETRO_API void retro_set_audio_sample(retro_audio_sample_t) {}
RETRO_API void retro_set_audio_sample_batch(
    retro_audio_sample_batch_t callback) {
  frontend.audio = callback;
}
RETRO_API void retro_set_input_poll(retro_input_poll_t callback) {
  frontend.poll = callback;
}
RETRO_API void retro_set_input_state(retro_input_state_t callback) {
  frontend.input = callback;
}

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
  info->library_name = "macXenos";
  info->library_version = MACXENOS_VERSION;
  info->valid_extensions = "iso|zar|xex";
  info->need_fullpath = true;
}

RETRO_API void retro_get_system_av_info(retro_system_av_info* info) {
  const PictureSize size = session ? session->size : PictureSize{};
  *info = {};
  info->geometry = {size.width, size.height, kMaxWidth, kMaxHeight,
                    16.0f / 9.0f};
  info->timing = {kFrameRate, static_cast<double>(kSampleRate)};
}

RETRO_API bool retro_load_game(const retro_game_info* game) {
  if (!game || !game->path) {
    return false;
  }
  fs::path path = fs::absolute(game->path);
  std::error_code error;
  // A game can also be a folder.
  if (fs::is_directory(path, error)) {
    path /= "default.xex";
  }
  if (!fs::is_regular_file(path, error)) {
    Log(RETRO_LOG_ERROR, "there is no game at %s", path.c_str());
    return false;
  }
  auto format = RETRO_PIXEL_FORMAT_XRGB8888;
  if (!frontend.environment(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &format)) {
    return false;
  }
  session = Session::Start(path);
  return session != nullptr;
}
RETRO_API void retro_unload_game() { session.reset(); }
RETRO_API void retro_run() {
  if (session) {
    session->Run();
  }
}

// macXenos cannot restart a game in place, and calls its own saved states
// unsafe.
RETRO_API void retro_reset() {}
RETRO_API size_t retro_serialize_size() { return 0; }
RETRO_API bool retro_serialize(void*, size_t) { return false; }
RETRO_API bool retro_unserialize(const void*, size_t) { return false; }
RETRO_API void retro_cheat_reset() {}
RETRO_API void retro_cheat_set(unsigned, bool, const char*) {}
RETRO_API void retro_set_controller_port_device(unsigned, unsigned) {}
RETRO_API bool retro_load_game_special(unsigned, const retro_game_info*,
                                       size_t) {
  return false;
}
RETRO_API unsigned retro_get_region() { return RETRO_REGION_NTSC; }
RETRO_API void* retro_get_memory_data(unsigned) { return nullptr; }
RETRO_API size_t retro_get_memory_size(unsigned) { return 0; }
