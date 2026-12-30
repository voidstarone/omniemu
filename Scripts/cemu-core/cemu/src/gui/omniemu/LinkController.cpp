// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/LinkController.h"

namespace OmniEmu
{
	namespace
	{
		constexpr float StickDeadzone = 0.1f;

		/// Cemu's number for each `PadButton`; none for the triggers, which are
		/// axes to it.
		constexpr uint32 NoButton = kButtonMAX;
		constexpr std::array<uint32, PadButtonCount> ButtonIds{
			kButton0, kButton1, kButton2, kButton3, kButton4, kButton5, kButton6, kButton7,
			kButton8, kButton9, NoButton, NoButton, kButton13, kButton12, kButton15, kButton14,
		};

		float Travel(const std::atomic<int32_t>& axis)
		{
			return std::clamp(axis.load(std::memory_order_relaxed) / 32767.0f, -1.0f, 1.0f);
		}
	} // namespace

	LinkController::LinkController(Pad& pad, uint32 index)
		: ControllerBase(fmt::format("omniemu{}", index), fmt::format("Player {}", index + 1)), m_pad(pad)
	{
		m_settings.axis.deadzone = StickDeadzone;
		m_settings.rotation.deadzone = StickDeadzone;
		// Cemu would take whatever is held at the start for the resting state.
		m_is_calibrated = true;
	}

	ControllerState LinkController::raw_state()
	{
		ControllerState state;
		const uint32 buttons = m_pad.buttons.load(std::memory_order_acquire);
		for (uint32 i = 0; i < PadButtonCount; ++i)
		{
			if ((buttons >> i & 1) && ButtonIds[i] != NoButton)
				state.buttons.SetButtonState(ButtonIds[i], true);
		}
		state.axis = {Travel(m_pad.sticks[0]), Travel(m_pad.sticks[1])};
		state.rotation = {Travel(m_pad.sticks[2]), Travel(m_pad.sticks[3])};
		state.trigger = {float(buttons >> PadZL & 1), float(buttons >> PadZR & 1)};
		return state;
	}

	LinkTouchController::LinkTouchController(Pad& pad, uint32 index, const std::atomic<uint32_t>& touch)
		: LinkController(pad, index), m_touch(touch)
	{
	}

	bool LinkTouchController::has_position()
	{
		return Touch::Unpacked(m_touch.load(std::memory_order_acquire)).is_down;
	}

	glm::vec2 LinkTouchController::get_position()
	{
		const Touch touch = Touch::Unpacked(m_touch.load(std::memory_order_acquire));
		return {touch.x / float(Touch::Max), touch.y / float(Touch::Max)};
	}

	PositionVisibility LinkTouchController::GetPositionVisibility()
	{
		return has_position() ? PositionVisibility::FULL : PositionVisibility::NONE;
	}
} // namespace OmniEmu
