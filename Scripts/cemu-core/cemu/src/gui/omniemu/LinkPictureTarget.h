// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#pragma once

#include "Cafe/HW/Latte/Renderer/Metal/MetalCommon.h"
#include "Cafe/HW/Latte/Renderer/Metal/MetalPresentTarget.h"
#include "omniemu/link_layout.h"

namespace OmniEmu
{
	/// One of the console's screens, drawn into a texture and copied to the
	/// player once the GPU is done, without anything waiting for it.
	template<typename TExchange>
	class LinkPictureTarget final : public MetalPresentTarget
	{
	public:
		/// `screen` is the bit of `screens` that says whether this one is shown.
		LinkPictureTarget(MTL::Device* device, TExchange& exchange, const std::atomic<uint32_t>& screens, Screens screen);
		~LinkPictureTarget() override;

		void Resize(const Vector2i&) override {}
		void SetPixelFormat(MTL::PixelFormat format) override;
		bool Acquire() override;
		MTL::Texture* GetTexture() const override { return m_isAcquired ? m_texture : nullptr; }
		void Present(MTL::CommandBuffer* commandBuffer) override;

	private:
		using PictureType = typename TExchange::PictureType;

		/// What the GPU writes to. Shared with it, so that a target can go
		/// while a frame is still being drawn.
		struct Copies
		{
			struct Copy
			{
				MTL::Buffer* buffer{};
				std::atomic_bool isBusy{};
			};

			explicit Copies(MTL::Device* device);
			~Copies();
			Copy* TakeFree();
			void Publish(Copy& copy, TExchange& exchange);

			std::array<Copy, 3> copies;
			std::mutex publishMutex;
		};

		static constexpr uint32_t BytesPerRow = PictureType::Width * 4;

		MTL::Device* m_device;
		TExchange& m_exchange;
		const std::atomic<uint32_t>& m_screens;
		Screens m_screen;
		MTL::Texture* m_texture = nullptr;
		bool m_isAcquired = false;
		std::shared_ptr<Copies> m_copies;
	};

	extern template class LinkPictureTarget<TVExchange>;
	extern template class LinkPictureTarget<GamePadExchange>;
} // namespace OmniEmu
