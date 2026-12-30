// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

// The memory the libretro core and Cemu share: fixed-width fields and
// lock-free atomics only.

#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <string_view>

namespace OmniEmu
{
	constexpr uint32_t LinkMagic = 0x55494957;
	constexpr uint32_t LinkVersion = 1;
	/// Names the file with the shared memory, for Cemu.
	constexpr const char* LinkVariable = "OMNIEMU_LINK";

	/// The GamePad and four Pro Controllers, as many as the console takes.
	constexpr uint32_t PadCount = 5;
	constexpr uint32_t SampleRate = 48000;
	/// Stereo frames per output; a power of two.
	constexpr uint32_t AudioCapacity = 16384;

	static_assert(std::atomic<uint32_t>::is_always_lock_free);

	template<uint32_t W, uint32_t H>
	struct Picture
	{
		static constexpr uint32_t Width = W;
		static constexpr uint32_t Height = H;

		/// XRGB8888, tightly packed.
		std::array<uint32_t, W * H> pixels;
	};

	/// Three pictures: the writer fills one, the reader shows one, and the third
	/// waits in between. Neither side ever waits for the other.
	template<typename TPicture>
	struct PictureExchange
	{
		using PictureType = TPicture;
		static constexpr uint32_t Fresh = 4;

		/// The waiting picture's index, with `Fresh` until it is read.
		std::atomic<uint32_t> waiting;
		/// The writer's own.
		uint32_t writing;
		std::array<TPicture, 3> pictures;

		void Publish()
		{
			writing = waiting.exchange(writing | Fresh, std::memory_order_acq_rel) & 3;
		}

		bool Take(uint32_t& reading)
		{
			if (!(waiting.load(std::memory_order_acquire) & Fresh))
				return false;
			reading = waiting.exchange(reading, std::memory_order_acq_rel) & 3;
			return true;
		}
	};

	using TVExchange = PictureExchange<Picture<1920, 1080>>;
	using GamePadExchange = PictureExchange<Picture<854, 480>>;

	/// Which of the console's two screens the player shows, as bits.
	enum Screens : uint32_t
	{
		ScreenTV = 1,
		ScreenGamePad = 2,
	};

	/// The sound of one of the two screens. The counts run on and wrap.
	struct AudioOutput
	{
		std::atomic<uint32_t> written;
		std::atomic<uint32_t> read;
		std::array<int16_t, AudioCapacity * 2> samples;

		uint32_t Filled() const
		{
			return written.load(std::memory_order_acquire) - read.load(std::memory_order_acquire);
		}
	};

	/// Bits of `Pad::buttons`.
	enum PadButton : uint32_t
	{
		PadUp,
		PadDown,
		PadLeft,
		PadRight,
		PadPlus,
		PadMinus,
		PadStickL,
		PadStickR,
		PadL,
		PadR,
		PadZL,
		PadZR,
		PadA,
		PadB,
		PadX,
		PadY,
		PadButtonCount,
	};

	struct Pad
	{
		std::atomic<uint32_t> buttons;
		/// Left x and y, right x and y, right and up positive, -32767 to 32767.
		std::array<std::atomic<int32_t>, 4> sticks;
		std::atomic<uint32_t> rumbles;
	};

	/// A finger on the GamePad's screen, in one word so that it is never torn.
	struct Touch
	{
		static constexpr uint32_t Max = 0x7FFF;

		uint32_t x;
		uint32_t y;
		bool is_down;

		uint32_t Packed() const
		{
			return (is_down ? 1u << 30 : 0) | (x & Max) << 15 | (y & Max);
		}

		static Touch Unpacked(uint32_t word)
		{
			return {word >> 15 & Max, word & Max, (word >> 30 & 1) != 0};
		}
	};

	/// The player's choices, set before Cemu starts and never after.
	struct Settings
	{
		/// Cemu's CafeConsoleLanguage.
		uint32_t language;
		/// Whether what needs a new shader is left out until that is ready.
		uint32_t async_shaders;
	};

	enum class Stage : uint32_t
	{
		Starting,
		Running,
		Failed,
	};

	struct Link
	{
		uint32_t magic;
		uint32_t version;
		/// The player's process, Cemu's parent for as long as it lives.
		int32_t player;
		Settings settings;
		/// Goes up with every frame the player runs; stands still while paused.
		std::atomic<uint32_t> beat;
		std::atomic<uint32_t> should_quit;
		std::atomic<uint32_t> screens;
		std::atomic<Stage> stage;
		/// Why Cemu ended or is about to, when it knows.
		std::array<char, 1024> error;
		std::array<Pad, PadCount> pads;
		std::atomic<uint32_t> touch;
		AudioOutput tv_audio;
		AudioOutput gamepad_audio;
		TVExchange tv_picture;
		GamePadExchange gamepad_picture;

		void SetError(std::string_view text)
		{
			error[text.copy(error.data(), error.size() - 1)] = 0;
		}
	};
} // namespace OmniEmu
