// SPDX-FileCopyrightText: Copyright 2026 Tom Lee
// SPDX-License-Identifier: GPL-3.0-only

#include "controls.hpp"

#include <algorithm>
#include <map>

namespace {

using Source = std::function<int64_t(const Controls::State&)>;

const std::map<std::string, unsigned> super_nintendo_pad{
    {"Up", RETRO_DEVICE_ID_JOYPAD_UP},         {"Down", RETRO_DEVICE_ID_JOYPAD_DOWN},
    {"Left", RETRO_DEVICE_ID_JOYPAD_LEFT},     {"Right", RETRO_DEVICE_ID_JOYPAD_RIGHT},
    {"A", RETRO_DEVICE_ID_JOYPAD_A},           {"B", RETRO_DEVICE_ID_JOYPAD_B},
    {"X", RETRO_DEVICE_ID_JOYPAD_X},           {"Y", RETRO_DEVICE_ID_JOYPAD_Y},
    {"L", RETRO_DEVICE_ID_JOYPAD_L},           {"R", RETRO_DEVICE_ID_JOYPAD_R},
    {"Select", RETRO_DEVICE_ID_JOYPAD_SELECT}, {"Start", RETRO_DEVICE_ID_JOYPAD_START},
};
const std::map<std::string, unsigned> mega_drive_pad{
    {"Up", RETRO_DEVICE_ID_JOYPAD_UP},       {"Down", RETRO_DEVICE_ID_JOYPAD_DOWN},
    {"Left", RETRO_DEVICE_ID_JOYPAD_LEFT},   {"Right", RETRO_DEVICE_ID_JOYPAD_RIGHT},
    {"A", RETRO_DEVICE_ID_JOYPAD_Y},         {"B", RETRO_DEVICE_ID_JOYPAD_B},
    {"C", RETRO_DEVICE_ID_JOYPAD_A},         {"X", RETRO_DEVICE_ID_JOYPAD_L},
    {"Y", RETRO_DEVICE_ID_JOYPAD_X},         {"Z", RETRO_DEVICE_ID_JOYPAD_R},
    {"Mode", RETRO_DEVICE_ID_JOYPAD_SELECT}, {"Start", RETRO_DEVICE_ID_JOYPAD_START},
};
const std::map<std::string, unsigned> mouse{
    {"X", RETRO_DEVICE_ID_MOUSE_X},           {"Y", RETRO_DEVICE_ID_MOUSE_Y},
    {"Left", RETRO_DEVICE_ID_MOUSE_LEFT},     {"Right", RETRO_DEVICE_ID_MOUSE_RIGHT},
    {"Middle", RETRO_DEVICE_ID_MOUSE_MIDDLE}, {"Start", RETRO_DEVICE_ID_MOUSE_BUTTON_4},
};
// The trigger and the axes are not among them.
const std::map<std::string, unsigned> super_scope_buttons{
    {"Cursor", RETRO_DEVICE_ID_LIGHTGUN_AUX_A},
    {"Turbo", RETRO_DEVICE_ID_LIGHTGUN_AUX_B},
    {"Pause", RETRO_DEVICE_ID_LIGHTGUN_START},
};
const std::map<std::string, unsigned> gun_buttons{
    {"B", RETRO_DEVICE_ID_LIGHTGUN_AUX_A},
    {"C", RETRO_DEVICE_ID_LIGHTGUN_AUX_B},
    {"Start", RETRO_DEVICE_ID_LIGHTGUN_START},
};

Source Read(unsigned player, unsigned device, const std::map<std::string, unsigned>& ids, const std::string& input) {
    const auto id = ids.find(input);
    if (id == ids.end()) return {};
    return [=, id = id->second](const Controls::State& state) { return state(player, device, 0, id); };
}

/// ares' guns take a place in the picture from 0 to 65535, or -1 for none.
Source Gun(unsigned player, const std::map<std::string, unsigned>& buttons, const std::string& input) {
    const auto read = [player](const Controls::State& state, unsigned id) -> int64_t {
        return state(player, RETRO_DEVICE_LIGHTGUN, 0, id);
    };
    if (input == "X" || input == "Y") {
        const auto id = input == "X" ? RETRO_DEVICE_ID_LIGHTGUN_SCREEN_X : RETRO_DEVICE_ID_LIGHTGUN_SCREEN_Y;
        return [=](const Controls::State& state) -> int64_t {
            // Reloading is a shot beside the screen.
            if (read(state, RETRO_DEVICE_ID_LIGHTGUN_IS_OFFSCREEN) || read(state, RETRO_DEVICE_ID_LIGHTGUN_RELOAD)) {
                return -1;
            }
            return std::clamp<int64_t>(read(state, id) + 0x8000, 0, 0xffff);
        };
    }
    if (input == "Trigger") {
        return [=](const Controls::State& state) -> int64_t {
            return read(state, RETRO_DEVICE_ID_LIGHTGUN_TRIGGER) || read(state, RETRO_DEVICE_ID_LIGHTGUN_RELOAD);
        };
    }
    return Read(player, RETRO_DEVICE_LIGHTGUN, buttons, input);
}

/// How many players a device of ares is for.
unsigned Players(const std::string& device) {
    if (device == "Super Multitap" || device.starts_with("Team Player")) return 4;
    if (device == "Justifiers") return 2;
    return device.empty() ? 0 : 1;
}

} // namespace

Controls::Controls(Console console, bool takes_six_buttons)
    : console{console}, takes_six_buttons{takes_six_buttons} {}

void Controls::Choose(unsigned port, unsigned device) {
    // A second Justifier is part of the first.
    if (port < chosen.size()) chosen[port] = device;
}

std::string Controls::Device(unsigned device) const {
    if (device == RETRO_DEVICE_NONE) return {};
    if (console == Console::SuperNintendo) {
        switch (device) {
        case multitap: return "Super Multitap";
        case RETRO_DEVICE_MOUSE: return "Mouse";
        case gun:
        case super_scope: return "Super Scope";
        case first_justifier: return "Justifiers";
        default: return "Gamepad";
        }
    }
    switch (device) {
    case three_buttons: return "Control Pad";
    case six_buttons: return "Fighting Pad";
    case team_player: return "Team Player";
    case team_player_six_buttons: return "Team Player (Fighting Pads)";
    case RETRO_DEVICE_MOUSE: return "Mega Mouse";
    case gun:
    case menacer: return "Menacer";
    case justifiers: return "Justifiers";
    default: return takes_six_buttons ? "Fighting Pad" : "Control Pad";
    }
}

void Controls::Connect(ares::Node::System system) {
    const std::array<std::string, 2> devices{Device(chosen[0]), Device(chosen[1])};
    if (devices == connected && !bindings.empty()) return;
    bindings.clear();
    unsigned player = 0;
    for (unsigned index = 0; index < devices.size(); index++) {
        auto port = system->find<ares::Node::Port>(string{"Controller Port ", 1 + index});
        if (!port) continue;
        if (devices[index] != connected[index]) {
            port->disconnect();
            if (!devices[index].empty()) {
                port->allocate(devices[index].c_str());
                port->connect();
            }
            connected[index] = devices[index];
        }
        if (auto device = port->connected()) Bind(device, player);
        // The second port is never the first player's.
        player += std::max(1u, Players(devices[index]));
    }
}

void Controls::Bind(ares::Node::Object device, unsigned player) {
    const std::string name = (const char*)device->name();
    if (name == "Super Multitap") {
        for (auto& port : device->find<ares::Node::Port>()) {
            if (!port->connected()) {
                port->allocate("Gamepad");
                port->connect();
            }
            if (auto pad = port->connected()) Bind(pad, player);
            player++;
        }
        return;
    }
    for (auto& input : device->find<ares::Node::Input::Input>()) {
        // Devices for several players say "Player 2: Start".
        std::string label = (const char*)input->name();
        unsigned offset = 0;
        if (label.starts_with("Player ")) {
            offset = label[7] - '1';
            label.erase(0, label.find(": ") + 2);
        }
        if (auto source = Source(name, label, player + offset)) bindings.push_back({input, std::move(source)});
    }
}

std::function<int64_t(const Controls::State&)> Controls::Source(
    const std::string& device, const std::string& input, unsigned player
) const {
    if (device == "Super Scope") return Gun(player, super_scope_buttons, input);
    if (device == "Justifiers" || device == "Menacer") return Gun(player, gun_buttons, input);
    if (device == "Mouse" || device == "Mega Mouse") return ::Read(player, RETRO_DEVICE_MOUSE, mouse, input);
    return ::Read(player, RETRO_DEVICE_JOYPAD, console == Console::SuperNintendo ? super_nintendo_pad : mega_drive_pad, input);
}

void Controls::Read(const State& state) {
    for (auto& binding : bindings) {
        const auto value = binding.value(state);
        if (auto button = std::dynamic_pointer_cast<ares::Core::Input::Button>(binding.input)) {
            button->setValue(value != 0);
        } else if (auto axis = std::dynamic_pointer_cast<ares::Core::Input::Axis>(binding.input)) {
            axis->setValue(value);
        }
    }
}
