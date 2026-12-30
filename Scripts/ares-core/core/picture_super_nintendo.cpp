// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "picture.hpp"

namespace {

/// ares always has 512 pixels in a line, which most games fill in pairs.
class SuperNintendoPictureReader final : public PictureReader {
public:
    explicit SuperNintendoPictureReader(bool pal) : pal{pal} {}

    void Read(const uint32_t* source, size_t pitch, unsigned width, unsigned height, Picture& result) override {
        const bool fine = IsFine(source, pitch, width, height);
        const unsigned step = fine ? 1 : 2;
        result.width = width / step;
        result.height = height;
        result.pixels.resize(size_t{result.width} * height);
        auto target = result.pixels.data();
        for (unsigned y = 0; y < height; y++, source += pitch) {
            for (unsigned x = 0; x < width; x += step) *target++ = source[x];
        }
    }

    Size Usual() const override { return {256, 224}; }
    Size Largest() const override { return {512, 480}; }

private:
    double Width() const override { return 256 * (pal ? 55.0 / 43.0 : 8.0 / 7.0); }

    static bool IsFine(const uint32_t* source, size_t pitch, unsigned width, unsigned height) {
        for (unsigned y = 0; y < height; y++, source += pitch) {
            for (unsigned x = 0; x + 1 < width; x += 2) {
                if (source[x] != source[x + 1]) return true;
            }
        }
        return false;
    }

    const bool pal;
};

} // namespace

std::unique_ptr<PictureReader> MakeSuperNintendoPictureReader(bool pal) {
    return std::make_unique<SuperNintendoPictureReader>(pal);
}
