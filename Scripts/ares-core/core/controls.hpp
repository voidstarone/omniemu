// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <array>
#include <functional>
#include <string>
#include <vector>

#include <ares/ares.hpp>
#include <libretro.h>

#include "games.hpp"

/// What is in the console's two controller ports, and what the players do
/// with it. Device ids are those Snes9x and Genesis Plus GX use.
class Controls {
public:
    static constexpr unsigned
        gun = RETRO_DEVICE_LIGHTGUN,
        multitap = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 0),
        super_scope = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_LIGHTGUN, 0),
        first_justifier = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_LIGHTGUN, 1),
        three_buttons = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 0),
        six_buttons = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 1),
        team_player = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 5),
        team_player_six_buttons = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_JOYPAD, 6),
        menacer = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_LIGHTGUN, 1),
        justifiers = RETRO_DEVICE_SUBCLASS(RETRO_DEVICE_LIGHTGUN, 2);

    using State = std::function<int16_t(unsigned port, unsigned device, unsigned index, unsigned id)>;

    Controls(Console console, bool takes_six_buttons);

    void Choose(unsigned port, unsigned device);
    /// Plugs in what was chosen since the last time.
    void Connect(ares::Node::System console);
    /// Has ares see what the players hold now.
    void Read(const State& state);

private:
    /// An input of ares, and where its value comes from.
    struct Binding {
        ares::Node::Input::Input input;
        std::function<int64_t(const State&)> value;
    };

    std::string Device(unsigned device) const;
    void Bind(ares::Node::Object device, unsigned player);
    std::function<int64_t(const State&)> Source(const std::string& device, const std::string& input, unsigned player) const;

    const Console console;
    const bool takes_six_buttons;
    std::array<unsigned, 2> chosen{RETRO_DEVICE_JOYPAD, RETRO_DEVICE_JOYPAD};
    std::array<std::string, 2> connected;
    std::vector<Binding> bindings;
};
