// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/PlayerWatch.h"

#include <time.h>
#include <unistd.h>

namespace OmniEmu
{
	namespace
	{
		constexpr uint64 Millisecond = 1'000'000;
		/// The player draws at least 50 times a second, so this is a pause and
		/// not a late frame.
		constexpr uint64 PauseAfter = 400 * Millisecond;
		constexpr useconds_t TickMicroseconds = 4000;
	} // namespace

	void PlayerWatch::Run(const std::function<void()>& onTick)
	{
		while (!IsPlayerGone())
		{
			if (ShouldPause())
			{
				// Nothing here may take a lock: a stopped thread may hold it.
				m_pause.Pause();
			}
			else
			{
				m_pause.Resume();
				onTick();
			}
			usleep(TickMicroseconds);
		}
		m_pause.Resume();
	}

	/// A player that crashed leaves this process to another parent.
	bool PlayerWatch::IsPlayerGone() const
	{
		return m_link.should_quit.load(std::memory_order_acquire) != 0 || getppid() != m_link.player;
	}

	bool PlayerWatch::ShouldPause()
	{
		const uint32_t beat = m_link.beat.load(std::memory_order_acquire);
		const uint64 now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
		if (beat != m_lastBeat)
		{
			m_lastBeat = beat;
			m_lastBeatTime = now;
			m_hasBeaten = true;
		}
		return m_hasBeaten && now - m_lastBeatTime > PauseAfter;
	}
} // namespace OmniEmu
