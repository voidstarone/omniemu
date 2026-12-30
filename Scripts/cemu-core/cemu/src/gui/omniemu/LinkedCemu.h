// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "Cafe/CafeSystem.h"
#include "audio/IAudioAPI.h"
#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// Cemu without windows, running one game for the player it is linked to.
	class LinkedCemu final : public CafeSystem::SystemImplementation
	{
	public:
		explicit LinkedCemu(Link& link)
			: m_link(link) {}

		/// Ends the process, whatever happens.
		[[noreturn]] void Run(const fs::path& game);

		void CafeRecreateCanvas() override;
		void CafePPCProcessExit() override;
		void CafeUSBInputChanged() override {}

	private:
		std::optional<std::string> Prepare(const fs::path& game);
		std::optional<std::string> SetFolders() const;
		void ApplySettings() const;
		void ConnectAudio();
		void Watch();
		[[noreturn]] void Leave();

		Link& m_link;
		std::atomic_bool m_hasGameEnded = false;
	};
} // namespace OmniEmu
