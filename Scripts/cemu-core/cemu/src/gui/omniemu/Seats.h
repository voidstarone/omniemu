// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// Gives the first player the GamePad, and each other one a Pro Controller
	/// with the first button they press: games count the pads that are there.
	class Seats
	{
	public:
		explicit Seats(Link& link);

		/// Lets in whoever pressed a button.
		void Update();

	private:
		Link& m_link;
		std::array<bool, PadCount> m_isTaken{};
	};
} // namespace OmniEmu
