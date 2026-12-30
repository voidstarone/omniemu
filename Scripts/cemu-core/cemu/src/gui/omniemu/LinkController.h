// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "input/api/Controller.h"
#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// One of the player's pads. Its buttons are numbered like XInput's, so
	/// that Cemu's mappings for those fit.
	class LinkController : public ControllerBase
	{
	public:
		LinkController(Pad& pad, uint32 index);

		std::string_view api_name() const override { return "OmniEmu"; }
		InputAPI::Type api() const override { return InputAPI::XInput; }
		bool is_connected() override { return true; }
		bool has_rumble() override { return true; }
		void start_rumble() override { m_pad.rumbles = 1; }
		void stop_rumble() override { m_pad.rumbles = 0; }

		ControllerState raw_state() override;

	private:
		Pad& m_pad;
	};

	/// The pad that has a screen to touch.
	class LinkTouchController final : public LinkController
	{
	public:
		LinkTouchController(Pad& pad, uint32 index, const std::atomic<uint32_t>& touch);

		bool has_position() override;
		glm::vec2 get_position() override;
		PositionVisibility GetPositionVisibility() override;

	private:
		const std::atomic<uint32_t>& m_touch;
	};
} // namespace OmniEmu
