#pragma once

#include "Cafe/HW/Latte/Renderer/Metal/MetalCommon.h"
#include "util/math/vector2.h"

// where finished frames of one screen go
class MetalPresentTarget
{
public:
	virtual ~MetalPresentTarget() = default;

	virtual void Resize(const Vector2i& size) = 0;
	virtual void SetPixelFormat(MTL::PixelFormat format) = 0;

	// makes a texture ready to draw the next frame into. Returns false if there is none
	virtual bool Acquire() = 0;
	// null unless acquired
	virtual MTL::Texture* GetTexture() const = 0;
	virtual void Present(MTL::CommandBuffer* commandBuffer) = 0;
};
