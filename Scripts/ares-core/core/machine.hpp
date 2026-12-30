// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <cstdint>
#include <memory>
#include <span>
#include <vector>

#include <ares/ares.hpp>

#include "controls.hpp"
#include "games.hpp"
#include "mixer.hpp"
#include "picture.hpp"

/// A console with a game in it. ares can only have one at a time.
///
/// ares calls back on small stacks of its own, so nothing of the player's is
/// called from there: pictures and sound wait here until a frame is over.
class Machine final : private ares::Platform {
public:
    /// Nil if ares does not take the game.
    static std::unique_ptr<Machine> Make(std::unique_ptr<Game> game);
    ~Machine();

    /// Runs until the next picture. `state` tells what the players do.
    void Run(const Controls::State& state);
    void Reset();

    std::vector<uint8_t> SaveState();
    bool LoadState(std::span<const uint8_t> state);

    /// The game's own saves, or its clock. The player may write to it until the
    /// first frame.
    std::span<uint8_t> Memory(unsigned id);

    void OpenTray();
    bool IsTrayOpen() const { return tray != Tray::Closed || !game->medium; }
    /// Closes the tray with this disc in it, or none.
    void CloseTray(std::shared_ptr<vfs::directory> disc);

    const Game& Info() const { return *game; }
    const PictureReader& Reader() const { return *reader; }
    const Picture& LastPicture() const { return picture; }
    bool IsPAL() const;
    double Rate() const { return rate; }
    Controls& Ports() { return controls; }
    Mixer& Sound() { return mixer; }

private:
    explicit Machine(std::unique_ptr<Game> game);
    bool Build();
    void Start();
    void Insert(const char* slot);
    void SaveMemory();

    // ares::Platform
    auto attach(ares::Node::Object node) -> void override;
    auto detach(ares::Node::Object node) -> void override;
    auto pak(ares::Node::Object node) -> std::shared_ptr<vfs::directory> override;
    auto video(ares::Node::Video::Screen screen, const u32* data, u32 pitch, u32 width, u32 height) -> void override;
    auto refreshRateHint(double refreshRate) -> void override { rate = refreshRate; }
    auto audio(ares::Node::Audio::Stream) -> void override { mixer.Mix(); }

    /// The console needs to see the tray open for a while.
    enum class Tray { Closed, Open, Closing };
    static constexpr unsigned frames_until_closed = 180;

    const std::unique_ptr<Game> game;
    const std::unique_ptr<PictureReader> reader;
    Controls controls;
    Mixer mixer;
    Picture picture;
    double rate = 60;
    ares::Node::System console;
    bool started = false;
    Tray tray = Tray::Closed;
    unsigned frames_left = 0;
};
