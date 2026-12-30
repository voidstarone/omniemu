// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "picture.hpp"

#include <md/md.hpp>

namespace {

/// ares always has 1280 pixels in a line, for the console's 320 or 256.
class MegaDrivePictureReader final : public PictureReader {
public:
    explicit MegaDrivePictureReader(bool pal) : pal{pal} {}

    void Read(const uint32_t* source, size_t pitch, unsigned width, unsigned height, Picture& result) override {
        const unsigned step = ares::MegaDrive::vdp.h40() ? 4 : 5;
        result.width = width / step;
        result.height = height;
        result.pixels.resize(size_t{result.width} * height);
        auto target = result.pixels.data();
        for (unsigned y = 0; y < height; y++, source += pitch) {
            for (unsigned x = 0; x < result.width; x++) *target++ = source[x * step + step / 2];
        }
    }

    Size Usual() const override { return {320, 224}; }
    Size Largest() const override { return {320, 480}; }

private:
    double Width() const override { return 320 * (pal ? 41.0 / 37.0 : 32.0 / 35.0); }

    const bool pal;
};

} // namespace

std::unique_ptr<PictureReader> MakeMegaDrivePictureReader(bool pal) {
    return std::make_unique<MegaDrivePictureReader>(pal);
}
