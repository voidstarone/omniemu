// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <cstdint>
#include <vector>

#include <ares/ares.hpp>

/// A picture as the console made it, one pixel each.
struct Picture {
    unsigned width = 0;
    unsigned height = 0;
    std::vector<uint32_t> pixels;

    size_t pitch() const { return width * sizeof(uint32_t); }
};

/// Takes a picture from ares, which has several pixels for each of the
/// console's, back to its real size.
class PictureReader {
public:
    virtual ~PictureReader() = default;
    virtual void Read(const uint32_t* source, size_t pitch, unsigned width, unsigned height, Picture& result) = 0;
    /// The usual size, and the largest one.
    struct Size {
        unsigned width;
        unsigned height;
    };
    virtual Size Usual() const = 0;
    virtual Size Largest() const = 0;
    /// The shape a picture of so many lines had on a television. Interlaced
    /// ones have twice the lines in the same place.
    double Aspect(unsigned height) const { return Width() / (height > 300 ? height / 2.0 : height); }

protected:
    /// A line's width, in the height of one.
    virtual double Width() const = 0;
};

std::unique_ptr<PictureReader> MakeSuperNintendoPictureReader(bool pal);
std::unique_ptr<PictureReader> MakeMegaDrivePictureReader(bool pal);
