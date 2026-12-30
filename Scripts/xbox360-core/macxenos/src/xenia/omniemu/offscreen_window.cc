// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/offscreen_window.h"

namespace xe {
namespace omniemu {

OffscreenWindow::OffscreenWindow(HostContext& context,
                                 ui::metal::MetalFrameSink& sink)
    : Window(context, "macXenos", sink.width(), sink.height()),
      context_(context),
      sink_(sink) {
  context_.SetFrameHandler([this] { OnPaint(); });
}

OffscreenWindow::~OffscreenWindow() {
  context_.SetFrameHandler(nullptr);
  EnterDestructor();
}

uint32_t OffscreenWindow::GetLatestDpiImpl() const {
  return GetMediumDpi() * sink_.height() / 720;
}

bool OffscreenWindow::OpenImpl() {
  WindowDestructionReceiver destruction_receiver(this);
  OnActualSizeUpdate(sink_.width(), sink_.height(),
                     WindowResizeAction::kAutoMaximize, destruction_receiver);
  OnFocusUpdate(true, destruction_receiver);
  return true;
}

std::unique_ptr<ui::Surface> OffscreenWindow::CreateSurfaceImpl(
    ui::Surface::TypeFlags allowed_types) {
  if (!(allowed_types & ui::Surface::kTypeFlag_MetalFrameSink)) {
    return nullptr;
  }
  return std::make_unique<ui::metal::MetalFrameSinkSurface>(sink_);
}

}  // namespace omniemu
}  // namespace xe
