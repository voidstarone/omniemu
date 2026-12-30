// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "omniemu/ProcessPause.h"
#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// Follows the player from a thread of its own: pauses with it, and leaves
	/// with it even when it crashed.
	class PlayerWatch
	{
	public:
		explicit PlayerWatch(Link& link)
			: m_link(link) {}

		/// Calls `onTick` while the game runs. Returns once the player is gone
		/// or wants the game to end, with nothing paused.
		void Run(const std::function<void()>& onTick);

	private:
		bool IsPlayerGone() const;
		bool ShouldPause();

		Link& m_link;
		ProcessPause m_pause;
		uint32_t m_lastBeat = 0;
		uint64 m_lastBeatTime = 0;
		bool m_hasBeaten = false;
	};
} // namespace OmniEmu
