// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: GPL-2.0-or-later

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "common/assert.h"
#include "common/logging/log.h"
#include "core/debug_state.h"
#include "core/emulator_settings.h"
#include "core/libraries/audio/audioout.h"
#include "core/libraries/audio/audioout_backend.h"
#include "core/user_settings.h"
#include "input/controller.h"
#include "omniemu/host_link.h"

namespace OmniEmu {

namespace {

using namespace Libraries::AudioOut;
using Libraries::Pad::OrbisPadButtonDataOffset;

/// The player draws at least 50 times a second, so this is a pause and not a
/// late frame.
constexpr u64 PauseAfterMs = 400;

u64 NowMs() {
    using namespace std::chrono;
    return duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}

Link* Open() {
    const char* path = std::getenv(LinkVariable);
    if (path == nullptr) {
        return nullptr;
    }
    const int file = open(path, O_RDWR);
    ASSERT_MSG(file >= 0, "Cannot open the player's memory at {}", path);
    void* memory = mmap(nullptr, sizeof(Link), PROT_READ | PROT_WRITE, MAP_SHARED, file, 0);
    close(file);
    // Gone from the disk now, even if both processes crash.
    unlink(path);
    ASSERT_MSG(memory != MAP_FAILED, "Cannot map the player's memory");
    auto* link = static_cast<Link*>(memory);
    ASSERT_MSG(link->magic == LinkMagic && link->version == LinkVersion,
               "The player is of another version");
    return link;
}

/// Mixes a port down to stereo and hands it over, waiting while the player has
/// enough: that keeps the game at the player's speed.
class LinkPort final : public PortBackend {
public:
    LinkPort(AudioPort& port_, const PortOut& out)
        : port{port_}, format{out.format_info}, frames{out.buffer_frames} {
        for (auto& gain : gains) {
            gain.store(1.0f, std::memory_order_relaxed);
        }
    }

    ~LinkPort() override {
        port.is_open.store(0, std::memory_order_release);
    }

    void Output(void* data) override {
        if (data == nullptr) {
            return;
        }
        const u32 limit = std::max(frames * 2, SampleRate / 20);
        while (port.Filled() + frames > limit) {
            std::this_thread::sleep_for(std::chrono::microseconds(500));
        }
        const u32 start = port.written.load(std::memory_order_relaxed);
        for (u32 i = 0; i < frames; ++i) {
            const auto [left, right] = Mix(data, i);
            const u32 place = ((start + i) % AudioCapacity) * 2;
            port.samples[place] = left;
            port.samples[place + 1] = right;
        }
        port.written.store(start + frames, std::memory_order_release);
    }

    void SetVolume(const std::array<int, 8>& volumes) override {
        for (u32 i = 0; i < gains.size(); ++i) {
            gains[i].store(static_cast<float>(volumes[i]) / 32768.0f, std::memory_order_relaxed);
        }
    }

    u32 GetOutputChannels() const override {
        return 2;
    }

    bool SharesMainDevice() const override {
        return true;
    }

private:
    float Sample(const void* data, u32 frame, u32 speaker) const {
        const u32 channel = format.channel_layout[speaker];
        const u32 index = frame * format.num_channels + channel;
        const float value = format.is_float
                                ? static_cast<const float*>(data)[index]
                                : static_cast<const s16*>(data)[index] / 32768.0f;
        return value * gains[channel].load(std::memory_order_relaxed);
    }

    std::pair<float, float> Mix(const void* data, u32 frame) const {
        const float left = Sample(data, frame, 0);
        if (format.num_channels == 1) {
            return {left, left};
        }
        const float right = Sample(data, frame, 1);
        if (format.num_channels < 8) {
            return {left, right};
        }
        constexpr float Side = 0.7071f;
        const float center = Sample(data, frame, 2) * Side;
        return {left + center + (Sample(data, frame, 4) + Sample(data, frame, 6)) * Side,
                right + center + (Sample(data, frame, 5) + Sample(data, frame, 7)) * Side};
    }

    AudioPort& port;
    AudioFormatInfo format;
    u32 frames;
    std::array<std::atomic<float>, 8> gains;
};

/// For a game that opens more outputs than the player mixes.
class SilentPort final : public PortBackend {
public:
    explicit SilentPort(const PortOut& out)
        : length{std::chrono::microseconds(u64{out.buffer_frames} * 1000000 / out.sample_rate)} {}

    void Output(void*) override {
        std::this_thread::sleep_for(length);
    }
    void SetVolume(const std::array<int, 8>&) override {}
    u32 GetOutputChannels() const override {
        return 2;
    }
    bool SharesMainDevice() const override {
        return true;
    }

private:
    std::chrono::microseconds length;
};

class LinkAudioOut final : public AudioOutBackend {
public:
    explicit LinkAudioOut(Link& link_) : link{link_} {}

    std::unique_ptr<PortBackend> Open(PortOut& out) override {
        std::scoped_lock lock{mutex};
        const bool can_mix = out.sample_rate == SampleRate && out.buffer_frames * 2 <= AudioCapacity;
        for (auto& port : link.audio) {
            if (!can_mix || port.is_open.load(std::memory_order_acquire)) {
                continue;
            }
            port.written.store(port.read.load());
            port.is_open.store(1, std::memory_order_release);
            return std::make_unique<LinkPort>(port, out);
        }
        LOG_ERROR(Lib_AudioOut, "No room for another sound output");
        return std::make_unique<SilentPort>(out);
    }

private:
    Link& link;
    std::mutex mutex;
};

} // namespace

HostLink* HostLink::Get() {
    static const std::unique_ptr<HostLink> instance = [] {
        Link* link = Open();
        return std::unique_ptr<HostLink>(link ? new HostLink(*link) : nullptr);
    }();
    return instance.get();
}

HostLink::HostLink(Link& link_) : link{link_} {}

void HostLink::ApplySettings() const {
    const auto& settings = link.settings;
    // As a game's own settings, which are not written to the settings file.
    EmulatorSettings.SetReadbacksMode(settings.readbacks, true);
    EmulatorSettings.SetReadbackLinearImagesEnabled(settings.readbacks != GpuReadbacksMode::Disabled,
                                                    true);
    EmulatorSettings.SetFsrEnabled(settings.upscaling != 0, true);
    EmulatorSettings.SetPipelineCacheEnabled(settings.shader_cache != 0, true);
}

void HostLink::PublishPicture(const u8* pixels, u32 width, u32 height, bool is_bgra) {
    if (width > MaxWidth || height > MaxHeight) {
        return;
    }
    auto& picture = link.picture.pictures[writing];
    picture.width = width;
    picture.height = height;
    const u32 count = width * height;
    if (is_bgra) {
        std::memcpy(picture.pixels.data(), pixels, u64{count} * 4);
    } else {
        for (u32 i = 0; i < count; ++i) {
            u32 pixel;
            std::memcpy(&pixel, pixels + u64{i} * 4, 4);
            picture.pixels[i] =
                (pixel & 0xFF00FF00) | (pixel & 0xFF) << 16 | (pixel >> 16 & 0xFF);
        }
    }
    link.picture.Publish(writing);
}

bool HostLink::Update(Input::GameControllers& controllers) {
    // A player that crashed leaves this process to another parent.
    if (link.should_quit.load(std::memory_order_acquire) != 0 || getppid() != link.player) {
        return false;
    }
    UpdatePause();
    for (u32 i = 0; i < PadCount; ++i) {
        UpdatePad(controllers, i);
    }
    return true;
}

void HostLink::UpdatePause() {
    const u32 beat = link.beat.load(std::memory_order_acquire);
    const u64 now = NowMs();
    if (beat != last_beat) {
        last_beat = beat;
        last_beat_time = now;
        has_beaten = true;
    }
    const bool should_pause = has_beaten && now - last_beat_time > PauseAfterMs;
    if (should_pause == is_paused) {
        return;
    }
    is_paused = should_pause;
    if (should_pause) {
        DebugState.PauseGuestThreads();
    } else {
        DebugState.ResumeGuestThreads();
    }
}

void HostLink::UpdatePad(Input::GameControllers& controllers, u32 index) {
    const auto& source = link.pads[index];
    auto& known = pads[index];
    const u32 buttons = source.buttons.load(std::memory_order_acquire);
    auto* controller = controllers[index];

    // shadPS4 connects the first pad itself. Others join with a button.
    if (controller->user_id == Libraries::UserService::ORBIS_USER_SERVICE_USER_ID_INVALID) {
        auto* user = UserManagement.GetUserByPlayerIndex(index + 1);
        if (index == 0 || buttons == 0 || !user) {
            return;
        }
        controller->user_id = user->user_id;
        controller->ConnectController(nullptr);
        UserManagement.LoginUser(user, index + 1);
    }

    for (u32 changed = buttons ^ known.buttons; changed != 0; changed &= changed - 1) {
        const u32 bit = changed & -changed;
        controller->Button(static_cast<OrbisPadButtonDataOffset>(bit), (buttons & bit) != 0);
    }
    known.buttons = buttons;
    for (u32 axis = 0; axis < known.axes.size(); ++axis) {
        const u32 value = source.axes[axis].load(std::memory_order_acquire);
        if (value != known.axes[axis]) {
            known.axes[axis] = value;
            controller->Axis(static_cast<Input::Axis>(axis), static_cast<int>(value), false);
        }
    }
}

void HostLink::SetRumble(u32 pad, u8 small_motor, u8 large_motor) {
    if (pad < PadCount) {
        link.pads[pad].rumble.store(small_motor | large_motor << 8, std::memory_order_release);
    }
}

std::unique_ptr<AudioOutBackend> HostLink::MakeAudioBackend() {
    return std::make_unique<LinkAudioOut>(link);
}

} // namespace OmniEmu
