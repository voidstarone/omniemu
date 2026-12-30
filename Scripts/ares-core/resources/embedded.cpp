// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "embedded.hpp"

#define EMBEDDED(name) extern "C" const uint8_t embedded_##name[], embedded_##name##_end[]
EMBEDDED(sound_start);
EMBEDDED(games);
EMBEDDED(boards);

namespace embedded {

std::span<const uint8_t> SoundStart() { return {embedded_sound_start, embedded_sound_start_end}; }
std::span<const uint8_t> Games() { return {embedded_games, embedded_games_end}; }
std::span<const uint8_t> Boards() { return {embedded_boards, embedded_boards_end}; }

} // namespace embedded
