// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_LINK_FRAME_SINK_H_
#define XENIA_OMNIEMU_LINK_FRAME_SINK_H_

#include <memory>

#include "xenia/omniemu/link_layout.h"
#include "xenia/ui/metal/metal_frame_sink.h"

namespace xe {
namespace omniemu {

// Copies finished pictures to the player.
class LinkFrameSink final : public ui::metal::MetalFrameSink {
 public:
  LinkFrameSink(::omniemu::PictureExchange& exchange, uint32_t width,
                uint32_t height);
  ~LinkFrameSink() override;

  uint32_t width() const override { return width_; }
  uint32_t height() const override { return height_; }
  void* NextTexture(void* device) override;
  void Present(void* texture, void* command_buffer) override;

 private:
  struct State;

  uint32_t width_;
  uint32_t height_;
  // Shared with the command buffers still under way.
  std::shared_ptr<State> state_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_LINK_FRAME_SINK_H_
