// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <span>
#include <string_view>

/// The chips some Super Nintendo cartridges held, played without the programs
/// that were in them. bsnes' code does the work.
namespace chips {

/// What a chip may ask of the console.
struct Console {
    std::function<uint8_t(uint32_t address)> read;
    /// The last value on the bus, which is read where there is nothing.
    std::function<uint8_t()> open_bus;
};

class Chip {
public:
    virtual ~Chip() = default;
    virtual void Power() = 0;
    virtual uint8_t Read(uint32_t address, uint8_t open) = 0;
    virtual void Write(uint32_t address, uint8_t data) = 0;
    /// The memory a battery keeps, if there is one.
    virtual std::span<uint8_t> Saves() { return {}; }
    /// Shows every piece of the chip's memory, to save or restore it.
    virtual void Visit(const std::function<void(void* data, size_t size)>& visit) = 0;
};

/// Nil for a chip that only runs with its own program. There can be one of
/// each at a time.
std::unique_ptr<Chip> Make(std::string_view name, Console console);

} // namespace chips
