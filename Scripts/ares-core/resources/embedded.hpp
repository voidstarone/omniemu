// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <cstdint>
#include <span>

/// Files from ares that are built into the core.
namespace embedded {

/// The 64 bytes the Super Nintendo's sound chip starts from.
std::span<const uint8_t> SoundStart();
/// What ares knows of the console's games and cartridges.
std::span<const uint8_t> Games();
std::span<const uint8_t> Boards();

} // namespace embedded
