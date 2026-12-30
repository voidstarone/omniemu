// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

// Stands in for bsnes' own header of this name, with just what its chips use,
// so that their files are built as they are.

#pragma once

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cmath>
#include <cstring>
#include <functional>

using uint = unsigned int;

namespace SuperFamicom {

using int8 = int8_t;
using int16 = int16_t;
using int32 = int32_t;
using int64 = int64_t;
using uint8 = uint8_t;
using uint16 = uint16_t;
using uint32 = uint32_t;
using uint64 = uint64_t;

struct serializer {
    const std::function<void(void*, size_t)>& visit;

    template<typename T> void integer(T& value) { visit(&value, sizeof(value)); }
    template<typename T, size_t N> void array(T (&values)[N]) { visit(values, sizeof(values)); }
};

struct Bus {
    std::function<uint8(uint)> read;
};
extern Bus bus;

struct OpenBus {
    std::function<uint8()> value;
    operator uint8() const { return value(); }
};
struct CPU {
    struct {
        OpenBus mdr;
    } r;
};
extern CPU cpu;

#include <bsnes/sfc/coprocessor/cx4/cx4.hpp>
#include <bsnes/sfc/coprocessor/dsp1/dsp1.hpp>
#include <bsnes/sfc/coprocessor/dsp2/dsp2.hpp>
#include <bsnes/sfc/coprocessor/dsp4/dsp4.hpp>
#include <bsnes/sfc/coprocessor/st0010/st0010.hpp>

} // namespace SuperFamicom
