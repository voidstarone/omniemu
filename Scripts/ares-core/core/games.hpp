// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#pragma once

#include <memory>
#include <string>

#include <ares/ares.hpp>

enum class Console { SuperNintendo, MegaDrive, MegaCD };

/// A game as ares takes it.
struct Game {
    Console console;
    /// The console's name in ares, with the region the game is for.
    string system;
    /// What is in the console, such as its firmware.
    std::shared_ptr<vfs::directory> machine;
    /// What is on the cartridge or disc.
    std::shared_ptr<vfs::directory> medium;
    /// Whether it knows the six-button pad.
    bool takes_six_buttons = false;
};

/// Reads games and what goes with them from disk.
class GameLibrary {
public:
    /// `folder` is where the player keeps the consoles' firmware. `region` is
    /// one of ares' names, or empty to go by the game.
    GameLibrary(std::string folder, std::string region);

    /// Nil, with the reason in `error`, if the game cannot be played.
    std::unique_ptr<Game> Load(const std::string& path, std::string& error) const;
    std::shared_ptr<vfs::directory> LoadDisc(const std::string& path) const;

private:
    std::unique_ptr<Game> LoadCartridge(const std::string& path, Console console, std::string& error) const;
    std::unique_ptr<Game> LoadFromDisc(const std::string& path, std::string& error) const;

    std::string folder;
    std::string region;
};
