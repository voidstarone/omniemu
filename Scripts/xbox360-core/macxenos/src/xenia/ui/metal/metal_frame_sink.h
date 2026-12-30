// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_UI_METAL_METAL_FRAME_SINK_H_
#define XENIA_UI_METAL_METAL_FRAME_SINK_H_

#include <cstdint>

#include "xenia/ui/surface.h"

namespace xe {
namespace ui {
namespace metal {

// Takes the presenter's finished pictures where there is no CAMetalLayer.
// Metal objects are opaque pointers, as in the presenter.
class MetalFrameSink {
 public:
  virtual ~MetalFrameSink() = default;

  // Of every picture, in pixels.
  virtual uint32_t width() const = 0;
  virtual uint32_t height() const = 0;

  // The id<MTLTexture>, BGRA8, to draw the next picture into; null to skip this
  // one. Owned by the sink.
  virtual void* NextTexture(void* device) = 0;

  // The drawing into `texture` is encoded in the id<MTLCommandBuffer>, which
  // the caller commits next.
  virtual void Present(void* texture, void* command_buffer) = 0;
};

class MetalFrameSinkSurface final : public Surface {
 public:
  explicit MetalFrameSinkSurface(MetalFrameSink& sink) : sink_(sink) {}

  TypeIndex GetType() const override { return kTypeIndex_MetalFrameSink; }
  MetalFrameSink& sink() const { return sink_; }

 protected:
  bool GetSizeImpl(uint32_t& width_out, uint32_t& height_out) const override {
    width_out = sink_.width();
    height_out = sink_.height();
    return true;
  }

 private:
  MetalFrameSink& sink_;
};

}  // namespace metal
}  // namespace ui
}  // namespace xe

#endif  // XENIA_UI_METAL_METAL_FRAME_SINK_H_
