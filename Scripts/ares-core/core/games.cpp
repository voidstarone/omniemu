// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "games.hpp"

#include <algorithm>
#include <array>
#include <initializer_list>

#include <mia/mia.hpp>

#include "../resources/embedded.hpp"

// The parts of ares' own game loader for these three consoles.
namespace mia {

std::function<std::vector<u8>(string)> chipProgram;
std::function<std::vector<u8>(string)> databaseFile = [](string name) -> std::vector<u8> {
    auto file = name == "Super Famicom.bml"          ? embedded::Games()
                : name == "Super Famicom Boards.bml" ? embedded::Boards()
                                                     : std::span<const u8>{};
    return {file.begin(), file.end()};
};
std::function<string()> homeLocation = [] { return string{}; };
std::function<string()> saveLocation = [] { return string{}; };

auto operator+=(string& lhs, const string& rhs) -> string& {
    lhs.append(rhs);
    return lhs;
}

auto hexString(std::span<const u8> view) -> string {
    string s;
    for (u8 n : view) s.append(hex(n, 2L), " ");
    return s.stripRight();
}

auto System::locate() -> string {
    return {};
}

namespace Systems {
#include <mia/system/mega-cd.cpp>
#include <mia/system/mega-drive.cpp>
#include <mia/system/super-famicom.cpp>
} // namespace Systems

#include <mia/medium/medium.cpp>
#include <mia/pak/pak.cpp>

} // namespace mia

namespace {

struct Region {
    const char* name;
    const char* firmware;
};
// Most games speak English in the first of them they are for.
constexpr std::array regions{
    Region{"NTSC-U", "bios_CD_U.bin"},
    Region{"PAL", "bios_CD_E.bin"},
    Region{"NTSC-J", "bios_CD_J.bin"},
};

string Suffix(const std::string& path) {
    const string location{path.c_str()};
    string suffix = string{Location::suffix(location)}.downcase();
    if (suffix != ".zip") return suffix;
    Decode::ZIP archive;
    if (!archive.open(path.c_str())) return {};
    for (auto& file : archive.file) {
        auto inside = Location::suffix(file.name).downcase();
        for (auto known : {".sfc", ".smc", ".swc", ".fig", ".md", ".gen", ".smd", ".bin"}) {
            if (inside == known) return inside;
        }
    }
    return {};
}

bool Plays(const string& regions, const char* region) {
    // Super Nintendo games only tell the kind of television.
    auto list = nall::split_and_strip(regions, ",");
    return std::ranges::any_of(list, [&](const string& one) {
        return one == region || (one == "NTSC" && string{region}.beginsWith("NTSC"));
    });
}

bool TakesSixButtons(const std::shared_ptr<vfs::directory>& medium) {
    auto manifest = medium->read("manifest.bml");
    return manifest && manifest->reads().find("Fighting Pad");
}

std::vector<u8> ReadChipProgram(const std::string& folder, string chip) {
    // Either all in one file or, as bsnes takes them, in two.
    string base{folder.c_str(), "/", chip.downcase()};
    if (auto whole = file::read({base, ".rom"}); !whole.empty()) return whole;
    auto program = file::read({base, ".program.rom"});
    auto data = file::read({base, ".data.rom"});
    program.insert(program.end(), data.begin(), data.end());
    return program;
}

} // namespace

GameLibrary::GameLibrary(std::string folder_, std::string region_)
    : folder{std::move(folder_)}, region{std::move(region_)} {
    mia::chipProgram = [folder = folder](string chip) { return ReadChipProgram(folder, chip); };
}

std::unique_ptr<Game> GameLibrary::Load(const std::string& path, std::string& error) const {
    const auto suffix = Suffix(path);
    if (suffix == ".cue" || suffix == ".chd" || suffix == ".iso") return LoadFromDisc(path, error);
    if (suffix == ".sfc" || suffix == ".smc" || suffix == ".swc" || suffix == ".fig") {
        return LoadCartridge(path, Console::SuperNintendo, error);
    }
    return LoadCartridge(path, Console::MegaDrive, error);
}

std::unique_ptr<Game> GameLibrary::LoadCartridge(
    const std::string& path, Console console, std::string& error
) const {
    std::shared_ptr<mia::Pak> machine, medium;
    if (console == Console::SuperNintendo) {
        machine = std::make_shared<mia::Systems::SuperFamicom>();
        medium = std::make_shared<mia::Media::SuperFamicom>();
    } else {
        machine = std::make_shared<mia::Systems::MegaDrive>();
        medium = std::make_shared<mia::Media::MegaDrive>();
    }
    if (machine->load() != successful || medium->load(path.c_str()) != successful) {
        error = "This file is no game for the console.";
        return nullptr;
    }

    auto game = std::make_unique<Game>();
    game->console = console;
    game->machine = machine->pak;
    game->medium = medium->pak;
    const auto offered = medium->pak->attribute("region");
    std::string chosen = region;
    if (chosen.empty()) {
        chosen = "NTSC-U";
        for (auto& one : regions) {
            if (Plays(offered, one.name)) { chosen = one.name; break; }
        }
    }
    if (console == Console::SuperNintendo) {
        game->system = {"[Nintendo] Super Famicom (", chosen == "PAL" ? "PAL" : "NTSC", ")"};
    } else {
        game->system = {"[Sega] Mega Drive (", chosen.c_str(), ")"};
        game->takes_six_buttons = TakesSixButtons(medium->pak);
    }
    return game;
}

std::unique_ptr<Game> GameLibrary::LoadFromDisc(const std::string& path, std::string& error) const {
    auto medium = LoadDisc(path);
    if (!medium) {
        error = "The disc cannot be read.";
        return nullptr;
    }
    const auto offered = medium->attribute("region");
    for (auto& one : regions) {
        if (region.empty() ? !Plays(offered, one.name) : region != one.name) continue;
        auto machine = std::make_shared<mia::Systems::MegaCD>();
        if (machine->load(string{folder.c_str(), "/", one.firmware}) != successful) {
            error = std::string{"The console's firmware is missing: "} + one.firmware;
            continue;
        }
        auto game = std::make_unique<Game>();
        game->console = Console::MegaCD;
        game->system = {"[Sega] Mega CD (", one.name, ")"};
        game->machine = machine->pak;
        game->medium = medium;
        // The disc does not say; games that do not know it see three buttons.
        game->takes_six_buttons = true;
        return game;
    }
    return nullptr;
}

std::shared_ptr<vfs::directory> GameLibrary::LoadDisc(const std::string& path) const {
    mia::Media::MegaCD disc;
    if (disc.load(path.c_str()) != successful || !disc.pak->read("cd.rom")) return nullptr;
    return disc.pak;
}
