// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include <mach/mach.h>
#include <vector>

namespace OmniEmu
{
	/// Stops every thread but the one that calls it. Cemu has no pause of its
	/// own: its cores, GPU, timers and sound each keep going by themselves.
	class ProcessPause
	{
	public:
		ProcessPause();

		bool IsPaused() const { return m_isPaused; }
		void Pause();
		void Resume();

	private:
		bool Suspend(thread_act_t thread);
		size_t SuspendNewThreads();

		// Has its room from the start: a stopped thread may hold the heap's lock.
		std::vector<thread_act_t> m_suspended;
		bool m_isPaused = false;
	};
} // namespace OmniEmu
