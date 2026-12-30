// SPDX-FileCopyrightText: Copyright 2026 OmniEmu
// SPDX-License-Identifier: MPL-2.0

#include "omniemu/LinkPictureTarget.h"

namespace OmniEmu
{
	template<typename TExchange>
	LinkPictureTarget<TExchange>::Copies::Copies(MTL::Device* device)
	{
		for (auto& copy : copies)
			copy.buffer = device->newBuffer(BytesPerRow * PictureType::Height, MTL::ResourceStorageModeShared);
	}

	template<typename TExchange>
	LinkPictureTarget<TExchange>::Copies::~Copies()
	{
		for (auto& copy : copies)
			copy.buffer->release();
	}

	template<typename TExchange>
	typename LinkPictureTarget<TExchange>::Copies::Copy* LinkPictureTarget<TExchange>::Copies::TakeFree()
	{
		for (auto& copy : copies)
		{
			if (!copy.isBusy.exchange(true, std::memory_order_acquire))
				return &copy;
		}
		return nullptr;
	}

	template<typename TExchange>
	void LinkPictureTarget<TExchange>::Copies::Publish(Copy& copy, TExchange& exchange)
	{
		{
			std::scoped_lock lock(publishMutex);
			std::memcpy(exchange.pictures[exchange.writing].pixels.data(), copy.buffer->contents(), BytesPerRow * PictureType::Height);
			exchange.Publish();
		}
		copy.isBusy.store(false, std::memory_order_release);
	}

	template<typename TExchange>
	LinkPictureTarget<TExchange>::LinkPictureTarget(MTL::Device* device, TExchange& exchange, const std::atomic<uint32_t>& screens, Screens screen)
		: m_device(device), m_exchange(exchange), m_screens(screens), m_screen(screen), m_copies(std::make_shared<Copies>(device))
	{
		SetPixelFormat(MTL::PixelFormatBGRA8Unorm);
	}

	template<typename TExchange>
	LinkPictureTarget<TExchange>::~LinkPictureTarget()
	{
		m_texture->release();
	}

	template<typename TExchange>
	void LinkPictureTarget<TExchange>::SetPixelFormat(MTL::PixelFormat format)
	{
		if (m_texture && m_texture->pixelFormat() == format)
			return;
		NS_STACK_SCOPED MTL::TextureDescriptor* descriptor = MTL::TextureDescriptor::alloc()->init();
		descriptor->setPixelFormat(format);
		descriptor->setWidth(PictureType::Width);
		descriptor->setHeight(PictureType::Height);
		descriptor->setStorageMode(MTL::StorageModePrivate);
		descriptor->setUsage(MTL::TextureUsageRenderTarget);
		// a command buffer that draws into the old one keeps it
		if (m_texture)
			m_texture->release();
		m_texture = m_device->newTexture(descriptor);
	}

	template<typename TExchange>
	bool LinkPictureTarget<TExchange>::Acquire()
	{
		if (!m_isAcquired)
			m_isAcquired = (m_screens.load(std::memory_order_relaxed) & m_screen) != 0;
		return m_isAcquired;
	}

	template<typename TExchange>
	void LinkPictureTarget<TExchange>::Present(MTL::CommandBuffer* commandBuffer)
	{
		m_isAcquired = false;
		auto* copy = m_copies->TakeFree();
		if (!copy)
			return; // the GPU is three pictures behind

		NS_STACK_SCOPED auto* pool = NS::AutoreleasePool::alloc()->init();
		auto* encoder = commandBuffer->blitCommandEncoder();
		encoder->copyFromTexture(m_texture, 0, 0, MTL::Origin(0, 0, 0), MTL::Size(PictureType::Width, PictureType::Height, 1),
								 copy->buffer, 0, BytesPerRow, 0);
		encoder->endEncoding();
		commandBuffer->addCompletedHandler([copies = m_copies, copy, &exchange = m_exchange](MTL::CommandBuffer*) {
			copies->Publish(*copy, exchange);
		});
	}

	template class LinkPictureTarget<TVExchange>;
	template class LinkPictureTarget<GamePadExchange>;
} // namespace OmniEmu
