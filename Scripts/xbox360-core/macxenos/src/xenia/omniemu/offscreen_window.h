// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_OFFSCREEN_WINDOW_H_
#define XENIA_OMNIEMU_OFFSCREEN_WINDOW_H_

#include <cstdint>
#include <memory>

#include "xenia/omniemu/host_context.h"
#include "xenia/ui/metal/metal_frame_sink.h"
#include "xenia/ui/window.h"

namespace xe {
namespace omniemu {

// A window that is never on the screen: its pictures go to a frame sink.
class OffscreenWindow final : public ui::Window {
 public:
  OffscreenWindow(HostContext& context, ui::metal::MetalFrameSink& sink);
  ~OffscreenWindow() override;

 private:
  // Dialogs are laid out for a picture 720 lines high.
  uint32_t GetLatestDpiImpl() const override;
  bool OpenImpl() override;
  void RequestCloseImpl() override {}
  std::unique_ptr<ui::Surface> CreateSurfaceImpl(
      ui::Surface::TypeFlags allowed_types) override;
  void RequestPaintImpl() override { context_.RequestFrame(); }

  HostContext& context_;
  ui::metal::MetalFrameSink& sink_;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_OFFSCREEN_WINDOW_H_
