// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "audio/IAudioAPI.h"
#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// Hands one screen's sound to the player.
	class LinkAudio final : public IAudioAPI
	{
	public:
		LinkAudio(AudioOutput& output, uint32 channels, uint32 samplesPerBlock);

		AudioAPI GetType() const override { return AudioAPIEnd; }
		bool NeedAdditionalBlocks() const override;
		bool FeedBlock(sint16* data) override;
		bool Play() override { return true; }
		bool Stop() override { return true; }

	private:
		std::pair<sint16, sint16> Stereo(const sint16* frame) const;

		AudioOutput& m_output;
	};
} // namespace OmniEmu
