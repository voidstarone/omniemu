// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "mixer.hpp"

#include <algorithm>
#include <cmath>
#include <utility>

void Mixer::Add(ares::Node::Audio::Stream stream) {
    stream->setResamplerFrequency(rate);
    streams.push_back(std::move(stream));
}

void Mixer::Remove(ares::Node::Audio::Stream stream) {
    std::erase(streams, stream);
}

void Mixer::Mix() {
    while (!streams.empty() && std::ranges::all_of(streams, [](auto& stream) { return stream->pending(); })) {
        double mixed[2]{};
        for (auto& stream : streams) {
            double channels[16]{};
            const auto count = stream->read(channels);
            mixed[0] += channels[0];
            mixed[1] += channels[count > 1 ? 1 : 0];
        }
        for (auto sample : mixed) {
            samples.push_back(static_cast<int16_t>(std::lround(std::clamp(sample, -1.0, 1.0) * 32767)));
        }
    }
}

std::vector<int16_t> Mixer::Take() {
    return std::exchange(samples, {});
}
