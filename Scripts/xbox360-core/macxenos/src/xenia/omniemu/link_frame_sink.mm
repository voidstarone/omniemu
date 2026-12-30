// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/link_frame_sink.h"

#import <Metal/Metal.h>

#include <algorithm>
#include <array>
#include <cstring>
#include <mutex>

#include "xenia/base/logging.h"

namespace xe {
namespace omniemu {

namespace {

constexpr size_t kBytesPerPixel = 4;

// What the presenter draws into, and memory the GPU then copies it to.
struct Slot {
  id<MTLTexture> texture;
  id<MTLBuffer> pixels;
  bool is_busy;
};

}  // namespace

struct LinkFrameSink::State {
  explicit State(::omniemu::PictureExchange& exchange) : exchange(exchange) {}

  Slot* Find(id<MTLTexture> texture) {
    const auto slot = std::ranges::find(slots, texture, &Slot::texture);
    return slot == slots.end() ? nullptr : &*slot;
  }

  void Publish(const Slot& slot) {
    ::omniemu::Picture& picture = exchange.Writable();
    picture.width = uint32_t(slot.texture.width);
    picture.height = uint32_t(slot.texture.height);
    std::memcpy(picture.pixels.data(), slot.pixels.contents,
                size_t(picture.width) * picture.height * kBytesPerPixel);
    exchange.Publish();
  }

  ::omniemu::PictureExchange& exchange;
  std::mutex mutex;
  std::array<Slot, 3> slots{};
};

LinkFrameSink::LinkFrameSink(::omniemu::PictureExchange& exchange, uint32_t width, uint32_t height)
    : width_(width), height_(height), state_(std::make_shared<State>(exchange)) {}

LinkFrameSink::~LinkFrameSink() = default;

void* LinkFrameSink::NextTexture(void* device_ptr) {
  std::lock_guard<std::mutex> lock(state_->mutex);
  const auto slot = std::ranges::find(state_->slots, false, &Slot::is_busy);
  if (slot == state_->slots.end()) {
    return nullptr;
  }
  if (!slot->texture) {
    id<MTLDevice> device = (__bridge id<MTLDevice>)device_ptr;
    MTLTextureDescriptor* descriptor =
        [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                           width:width_
                                                          height:height_
                                                       mipmapped:NO];
    descriptor.usage = MTLTextureUsageRenderTarget;
    descriptor.storageMode = MTLStorageModePrivate;
    id<MTLTexture> texture = [device newTextureWithDescriptor:descriptor];
    id<MTLBuffer> pixels = [device newBufferWithLength:size_t(width_) * height_ * kBytesPerPixel
                                               options:MTLResourceStorageModeShared];
    if (!texture || !pixels) {
      XELOGE("OmniEmu: no memory for a {}x{} picture", width_, height_);
      return nullptr;
    }
    slot->texture = texture;
    slot->pixels = pixels;
  }
  slot->is_busy = true;
  return (__bridge void*)slot->texture;
}

void LinkFrameSink::Present(void* texture_ptr, void* command_buffer_ptr) {
  id<MTLTexture> texture = (__bridge id<MTLTexture>)texture_ptr;
  id<MTLCommandBuffer> command_buffer = (__bridge id<MTLCommandBuffer>)command_buffer_ptr;
  Slot* slot;
  {
    std::lock_guard<std::mutex> lock(state_->mutex);
    slot = state_->Find(texture);
  }
  if (!slot) {
    return;
  }

  const size_t row = texture.width * kBytesPerPixel;
  id<MTLBlitCommandEncoder> blit = [command_buffer blitCommandEncoder];
  [blit copyFromTexture:texture
                   sourceSlice:0
                   sourceLevel:0
                  sourceOrigin:MTLOriginMake(0, 0, 0)
                    sourceSize:MTLSizeMake(texture.width, texture.height, 1)
                      toBuffer:slot->pixels
             destinationOffset:0
        destinationBytesPerRow:row
      destinationBytesPerImage:row * texture.height];
  [blit endEncoding];

  std::shared_ptr<State> state = state_;
  [command_buffer addCompletedHandler:^(id<MTLCommandBuffer> finished) {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (finished.status == MTLCommandBufferStatusCompleted) {
      state->Publish(*slot);
    }
    slot->is_busy = false;
  }];
}

}  // namespace omniemu
}  // namespace xe
