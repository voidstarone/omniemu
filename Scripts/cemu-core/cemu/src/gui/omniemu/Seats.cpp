// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/Seats.h"

#include "input/ControllerFactory.h"
#include "input/InputManager.h"
#include "omniemu/LinkController.h"

namespace OmniEmu
{
	namespace
	{
		void Seat(uint32 player, EmulatedController::Type type, const std::shared_ptr<ControllerBase>& controller)
		{
			const auto emulated = ControllerFactory::CreateEmulatedController(player, type);
			emulated->add_controller(controller);
			emulated->set_default_mapping(controller);
			InputManager::instance().set_controller(emulated);
		}
	} // namespace

	Seats::Seats(Link& link)
		: m_link(link)
	{
		Seat(0, EmulatedController::VPAD, std::make_shared<LinkTouchController>(link.pads[0], 0, link.touch));
		m_isTaken[0] = true;
	}

	void Seats::Update()
	{
		for (uint32 i = 0; i < PadCount; ++i)
		{
			if (m_isTaken[i] || m_link.pads[i].buttons.load(std::memory_order_relaxed) == 0)
				continue;
			m_isTaken[i] = true;
			Seat(i, EmulatedController::Pro, std::make_shared<LinkController>(m_link.pads[i], i));
		}
	}
} // namespace OmniEmu
