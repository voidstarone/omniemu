// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/ProcessPause.h"

#include "Cafe/HW/Espresso/PPCState.h"

namespace OmniEmu
{
	namespace
	{
		constexpr size_t MaxThreads = 1024;
	}

	ProcessPause::ProcessPause()
	{
		m_suspended.reserve(MaxThreads);
	}

	void ProcessPause::Pause()
	{
		if (m_isPaused)
			return;
		m_isPaused = true;
		// A thread that was still running may have started another.
		while (SuspendNewThreads() > 0) {}
	}

	void ProcessPause::Resume()
	{
		if (!m_isPaused)
			return;
		m_isPaused = false;
		// The console's clock goes on from where it stood.
		PPCTimer_skipToNow();
		for (const thread_act_t thread : m_suspended)
		{
			thread_resume(thread);
			mach_port_deallocate(mach_task_self(), thread);
		}
		m_suspended.clear();
	}

	/// Returns false for one that is stopped already, or cannot be.
	bool ProcessPause::Suspend(thread_act_t thread)
	{
		if (m_suspended.size() == m_suspended.capacity() ||
			std::find(m_suspended.begin(), m_suspended.end(), thread) != m_suspended.end() ||
			thread_suspend(thread) != KERN_SUCCESS)
			return false;
		m_suspended.push_back(thread);
		return true;
	}

	size_t ProcessPause::SuspendNewThreads()
	{
		thread_act_array_t threads{};
		mach_msg_type_number_t count = 0;
		if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
			return 0;
		const thread_act_t self = pthread_mach_thread_np(pthread_self());
		size_t suspended = 0;
		for (mach_msg_type_number_t i = 0; i < count; ++i)
		{
			// Every suspended thread's port is kept until it is resumed.
			if (threads[i] != self && Suspend(threads[i]))
				++suspended;
			else
				mach_port_deallocate(mach_task_self(), threads[i]);
		}
		vm_deallocate(mach_task_self(), reinterpret_cast<vm_address_t>(threads), count * sizeof(thread_act_t));
		return suspended;
	}
} // namespace OmniEmu
