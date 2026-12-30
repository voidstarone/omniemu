// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <memory>
#include "common/types.h"
#include "omniemu/link_layout.h"

namespace Input {
class GameControllers;
}

namespace Libraries::AudioOut {
class AudioOutBackend;
}

namespace OmniEmu {

/// The player this process draws, plays and reads pads for.
class HostLink {
public:
    /// Nothing when shadPS4 runs by itself.
    static HostLink* Get();

    /// Puts the player's choices in place of shadPS4's own, for this run only.
    void ApplySettings() const;

    /// Takes a finished picture, tightly packed. Called from one thread.
    void PublishPicture(const u8* pixels, u32 width, u32 height, bool is_bgra);

    /// Passes the pads on, and pauses or ends the game with the player.
    /// Returns false once the game should end. Called from one thread.
    bool Update(Input::GameControllers& controllers);

    void SetRumble(u32 pad, u8 small_motor, u8 large_motor);

    std::unique_ptr<Libraries::AudioOut::AudioOutBackend> MakeAudioBackend();

private:
    explicit HostLink(Link& link_);

    void UpdatePause();
    void UpdatePad(Input::GameControllers& controllers, u32 index);

    struct PadState {
        u32 buttons{};
        std::array<u32, 6> axes{128, 128, 128, 128, 0, 0};
    };

    Link& link;
    u32 writing{0};
    u32 last_beat{};
    u64 last_beat_time{};
    bool has_beaten{};
    bool is_paused{};
    std::array<PadState, PadCount> pads{};
};

} // namespace OmniEmu
