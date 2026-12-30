// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/LinkAudio.h"

namespace OmniEmu
{
	LinkAudio::LinkAudio(AudioOutput& output, uint32 channels, uint32 samplesPerBlock)
		: IAudioAPI(SampleRate, channels, samplesPerBlock, 16), m_output(output)
	{
	}

	bool LinkAudio::NeedAdditionalBlocks() const
	{
		return m_output.Filled() < GetAudioDelay() * m_samplesPerBlock;
	}

	bool LinkAudio::FeedBlock(sint16* data)
	{
		if (m_output.Filled() + m_samplesPerBlock > AudioCapacity)
			return false;
		const uint32 start = m_output.written.load(std::memory_order_relaxed);
		for (uint32 i = 0; i < m_samplesPerBlock; ++i)
		{
			const auto [left, right] = Stereo(data + i * m_channels);
			const uint32 place = ((start + i) % AudioCapacity) * 2;
			m_output.samples[place] = left;
			m_output.samples[place + 1] = right;
		}
		m_output.written.store(start + m_samplesPerBlock, std::memory_order_release);
		return true;
	}

	/// Of more than two channels, the first two are the front pair.
	std::pair<sint16, sint16> LinkAudio::Stereo(const sint16* frame) const
	{
		return {frame[0], m_channels > 1 ? frame[1] : frame[0]};
	}
} // namespace OmniEmu
