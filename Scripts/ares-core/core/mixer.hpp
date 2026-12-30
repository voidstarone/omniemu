// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <cstdint>
#include <vector>

#include <ares/ares.hpp>

/// Mixes the console's sound chips.
class Mixer {
public:
    static constexpr unsigned rate = 48000;

    void Add(ares::Node::Audio::Stream stream);
    void Remove(ares::Node::Audio::Stream stream);
    /// Takes what every chip has ready.
    void Mix();
    /// Two channels, for which the caller finds a use.
    std::vector<int16_t> Take();

private:
    std::vector<ares::Node::Audio::Stream> streams;
    std::vector<int16_t> samples;
};
