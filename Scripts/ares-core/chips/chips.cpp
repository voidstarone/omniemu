// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "chip.hpp"

#include <type_traits>

#include <sfc/sfc.hpp>

namespace SuperFamicom {
Bus bus;
CPU cpu;
} // namespace SuperFamicom

namespace chips {
namespace {

template<typename Emulated>
class ChipImpl final : public Chip {
public:
    explicit ChipImpl(Emulated& chip) : chip{chip} {}

    void Power() override { chip.power(); }
    uint8_t Read(uint32_t address, uint8_t open) override { return chip.read(address, open); }
    void Write(uint32_t address, uint8_t data) override { chip.write(address, data); }
    void Visit(const std::function<void(void*, size_t)>& visit) override {
        SuperFamicom::serializer serializer{visit};
        chip.serialize(serializer);
    }
    std::span<uint8_t> Saves() override {
        if constexpr (std::is_same_v<Emulated, SuperFamicom::ST0010>) return chip.ram;
        else return {};
    }

private:
    Emulated& chip;
};

} // namespace

std::unique_ptr<Chip> Make(std::string_view name, Console console) {
    using namespace SuperFamicom;
    bus.read = std::move(console.read);
    cpu.r.mdr.value = std::move(console.open_bus);
    if (name == "DSP1" || name == "DSP1B") {
        dsp1.distance_bug = name == "DSP1";
        return std::make_unique<ChipImpl<DSP1>>(dsp1);
    }
    if (name == "DSP2") return std::make_unique<ChipImpl<DSP2>>(dsp2);
    if (name == "DSP4") return std::make_unique<ChipImpl<DSP4>>(dsp4);
    if (name == "ST010") return std::make_unique<ChipImpl<ST0010>>(st0010);
    if (name == "Cx4") return std::make_unique<ChipImpl<Cx4>>(cx4);
    return nullptr;
}

} // namespace chips
