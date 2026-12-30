// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "machine.hpp"

#include <libretro.h>

namespace ares::SuperFamicom {
auto load(Node::System& node, string name) -> bool;
auto option(string name, string value) -> bool;
} // namespace ares::SuperFamicom
namespace ares::MegaDrive {
auto load(Node::System& node, string name) -> bool;
} // namespace ares::MegaDrive

namespace {

constexpr auto cartridge_slot = "Cartridge Slot";
constexpr auto disc_tray = "Mega CD/Disc Tray";

std::unique_ptr<PictureReader> MakeReader(const Game& game) {
    const bool pal = (bool)game.system.find("PAL");
    return game.console == Console::SuperNintendo ? MakeSuperNintendoPictureReader(pal)
                                                  : MakeMegaDrivePictureReader(pal);
}

} // namespace

std::unique_ptr<Machine> Machine::Make(std::unique_ptr<Game> game) {
    std::unique_ptr<Machine> machine{new Machine{std::move(game)}};
    return machine->Build() ? std::move(machine) : nullptr;
}

Machine::Machine(std::unique_ptr<Game> game_)
    : game{std::move(game_)}, reader{MakeReader(*game)}, controls{game->console, game->takes_six_buttons} {}

Machine::~Machine() {
    if (console) console->unload();
    console.reset();
    if (ares::platform == this) ares::platform = nullptr;
}

bool Machine::Build() {
    ares::platform = this;
    if (game->console == Console::SuperNintendo) {
        // Draws each pixel at its time, as some games need.
        ares::SuperFamicom::option("Pixel Accuracy", "true");
        return ares::SuperFamicom::load(console, game->system);
    }
    return ares::MegaDrive::load(console, game->system);
}

bool Machine::IsPAL() const {
    return (bool)game->system.find("PAL");
}

void Machine::Insert(const char* slot) {
    if (auto port = console->find<ares::Node::Port>(slot)) {
        port->allocate();
        port->connect();
    }
}

/// Only now, as the player first fills in the saves and says what is plugged in.
void Machine::Start() {
    if (started) return;
    started = true;
    Insert(game->console == Console::MegaCD ? disc_tray : cartridge_slot);
    controls.Connect(console);
    console->power();
}

void Machine::Run(const Controls::State& state) {
    Start();
    controls.Connect(console);
    controls.Read(state);
    if (tray == Tray::Closing && --frames_left == 0) {
        tray = Tray::Closed;
        if (game->medium) Insert(disc_tray);
    }
    console->run();
}

void Machine::Reset() {
    Start();
    console->power(true);
}

std::vector<uint8_t> Machine::SaveState() {
    Start();
    auto state = console->serialize(true);
    return {state.data(), state.data() + state.size()};
}

bool Machine::LoadState(std::span<const uint8_t> state) {
    Start();
    serializer reader{state.data(), static_cast<u32>(state.size())};
    return console->unserialize(reader);
}

void Machine::SaveMemory() {
    if (started) console->save();
}

std::span<uint8_t> Machine::Memory(unsigned id) {
    SaveMemory();
    const auto file = [](const std::shared_ptr<vfs::directory>& pak, const char* name) -> std::span<uint8_t> {
        auto found = pak ? pak->write(name) : nullptr;
        return found ? std::span<uint8_t>{found->data(), found->size()} : std::span<uint8_t>{};
    };
    if (id == RETRO_MEMORY_RTC) return file(game->medium, "time.rtc");
    if (id != RETRO_MEMORY_SAVE_RAM) return {};
    if (game->console == Console::MegaCD) return file(game->machine, "backup.ram");
    for (auto name : {"save.ram", "save.eeprom", "download.ram", "upd96050.data.ram"}) {
        if (auto memory = file(game->medium, name); !memory.empty()) return memory;
    }
    return {};
}

void Machine::OpenTray() {
    if (game->console != Console::MegaCD || tray == Tray::Open) return;
    Start();
    if (auto port = console->find<ares::Node::Port>(disc_tray)) port->disconnect();
    tray = Tray::Open;
}

void Machine::CloseTray(std::shared_ptr<vfs::directory> disc) {
    if (tray != Tray::Open) return;
    game->medium = std::move(disc);
    tray = Tray::Closing;
    frames_left = frames_until_closed;
}

auto Machine::attach(ares::Node::Object node) -> void {
    if (auto stream = std::dynamic_pointer_cast<ares::Core::Audio::Stream>(node)) mixer.Add(stream);
    if (auto screen = std::dynamic_pointer_cast<ares::Core::Video::Screen>(node)) screen->setOverscan(false);
}

auto Machine::detach(ares::Node::Object node) -> void {
    if (auto stream = std::dynamic_pointer_cast<ares::Core::Audio::Stream>(node)) mixer.Remove(stream);
}

auto Machine::pak(ares::Node::Object node) -> std::shared_ptr<vfs::directory> {
    if (std::dynamic_pointer_cast<ares::Core::System>(node)) return game->machine;
    return game->medium;
}

auto Machine::video(ares::Node::Video::Screen, const u32* data, u32 pitch, u32 width, u32 height) -> void {
    reader->Read(data, pitch / sizeof(u32), width, height, picture);
}
