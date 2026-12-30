// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

// Stands in for the file ares makes of its firmware, most of which is
// Nintendo's and Sega's and must not be in here.

#pragma once

#include <resources/embedded.hpp>

namespace Resource::SuperFamicom {

inline const std::span<const uint8_t> IPLROM = embedded::SoundStart();

} // namespace Resource::SuperFamicom
