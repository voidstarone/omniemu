// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: GPL-2.0-or-later

// The memory the libretro core and shadPS4 share. One side is arm64 and the
// other x86_64 under Rosetta: fixed-width fields and lock-free atomics only.

#pragma once

#include <array>
#include <atomic>
#include <cstdint>

namespace OmniEmu {

constexpr uint32_t LinkMagic = 0x34535053;
constexpr uint32_t LinkVersion = 2;
/// Names the file with the shared memory, for shadPS4.
constexpr const char* LinkVariable = "OMNIEMU_LINK";

constexpr uint32_t MaxWidth = 1920;
constexpr uint32_t MaxHeight = 1080;
constexpr uint32_t PadCount = 4;
constexpr uint32_t SampleRate = 48000;
constexpr uint32_t AudioPortCount = 8;
/// Stereo frames per port; a power of two.
constexpr uint32_t AudioCapacity = 16384;

static_assert(std::atomic<uint32_t>::is_always_lock_free);

struct Picture {
    uint32_t width;
    uint32_t height;
    /// XRGB8888, tightly packed.
    std::array<uint32_t, MaxWidth * MaxHeight> pixels;
};

/// Three pictures: the writer fills one, the reader shows one, and the third
/// waits in between. Neither side ever waits for the other.
struct PictureExchange {
    static constexpr uint32_t Fresh = 4;

    /// The waiting picture's index, with `Fresh` until it is read.
    std::atomic<uint32_t> waiting;
    std::array<Picture, 3> pictures;

    void Publish(uint32_t& writing) {
        writing = waiting.exchange(writing | Fresh, std::memory_order_acq_rel) & 3;
    }

    bool Take(uint32_t& reading) {
        if (!(waiting.load(std::memory_order_acquire) & Fresh)) {
            return false;
        }
        reading = waiting.exchange(reading, std::memory_order_acq_rel) & 3;
        return true;
    }
};

/// One of the game's sound outputs. The counts run on and wrap.
struct AudioPort {
    std::atomic<uint32_t> is_open;
    std::atomic<uint32_t> written;
    std::atomic<uint32_t> read;
    std::array<float, AudioCapacity * 2> samples;

    uint32_t Filled() const {
        return written.load(std::memory_order_acquire) - read.load(std::memory_order_acquire);
    }
};

struct Pad {
    /// OrbisPadButtonDataOffset bits, without L2 and R2.
    std::atomic<uint32_t> buttons;
    /// Left x and y, right x and y, left and right trigger, 0 to 255.
    std::array<std::atomic<uint32_t>, 6> axes;
    /// Small motor in the low byte, large motor in the next.
    std::atomic<uint32_t> rumble;
};

/// The player's choices, set before shadPS4 starts and never after.
struct Settings {
    /// shadPS4's GpuReadbacksMode: how much the game sees of what was drawn.
    uint32_t readbacks;
    /// Whether what the game draws smaller is sharpened as it is enlarged.
    uint32_t upscaling;
    /// Whether finished shaders are kept for the next start.
    uint32_t shader_cache;
};

struct Link {
    uint32_t magic;
    uint32_t version;
    /// The player's process, shadPS4's parent for as long as it lives.
    int32_t player;
    /// Goes up with every frame the player runs; stands still while paused.
    std::atomic<uint32_t> beat;
    std::atomic<uint32_t> should_quit;
    Settings settings;
    std::array<Pad, PadCount> pads;
    std::array<AudioPort, AudioPortCount> audio;
    PictureExchange picture;
};

} // namespace OmniEmu
