// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#ifndef XENIA_OMNIEMU_HOST_CONTEXT_H_
#define XENIA_OMNIEMU_HOST_CONTEXT_H_

#include <CoreFoundation/CoreFoundation.h>

#include <atomic>
#include <chrono>
#include <functional>

#include "xenia/ui/windowed_app_context.h"

namespace xe {
namespace omniemu {

// The UI loop without an application: no Dock icon and no windows.
class HostContext final : public ui::WindowedAppContext {
 public:
  HostContext();
  ~HostContext() override;

  // Runs on the main thread until QuitFromUIThread.
  void Run();

  // What a frame does, on the UI thread.
  void SetFrameHandler(std::function<void()> handler) {
    frame_handler_ = std::move(handler);
  }

  // Asks for one frame, at most 60 a second. Callable from any thread.
  void RequestFrame();

 private:
  using Clock = std::chrono::steady_clock;

  void NotifyUILoopOfPendingFunctions() override;
  void PlatformQuitFromUIThread() override;

  void RunFrameIfDue();
  double SecondsToWait() const;

  CFRunLoopRef loop_;
  CFRunLoopSourceRef wake_source_;
  std::function<void()> frame_handler_;
  std::atomic<bool> is_frame_requested_{false};
  Clock::time_point next_frame_{};
  bool should_run_ = true;
};

}  // namespace omniemu
}  // namespace xe

#endif  // XENIA_OMNIEMU_HOST_CONTEXT_H_
