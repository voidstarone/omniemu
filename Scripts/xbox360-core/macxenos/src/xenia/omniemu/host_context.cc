// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/host_context.h"

#include <algorithm>

namespace xe {
namespace omniemu {

namespace {
constexpr auto kFrameInterval = std::chrono::microseconds(16667);
constexpr double kIdleSeconds = 1.0;
}  // namespace

HostContext::HostContext() : loop_(CFRunLoopGetCurrent()) {
  CFRunLoopSourceContext context = {};
  // Waking up is all it is for.
  context.perform = [](void*) {};
  wake_source_ = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context);
  CFRunLoopAddSource(loop_, wake_source_, kCFRunLoopDefaultMode);
}

HostContext::~HostContext() {
  CFRunLoopRemoveSource(loop_, wake_source_, kCFRunLoopDefaultMode);
  CFRelease(wake_source_);
}

void HostContext::Run() {
  while (should_run_) {
    ExecutePendingFunctionsFromUIThread();
    if (!should_run_) {
      break;
    }
    RunFrameIfDue();
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, SecondsToWait(), true);
  }
}

void HostContext::RequestFrame() {
  if (!is_frame_requested_.exchange(true, std::memory_order_acq_rel)) {
    NotifyUILoopOfPendingFunctions();
  }
}

void HostContext::NotifyUILoopOfPendingFunctions() {
  CFRunLoopSourceSignal(wake_source_);
  CFRunLoopWakeUp(loop_);
}

void HostContext::PlatformQuitFromUIThread() { should_run_ = false; }

void HostContext::RunFrameIfDue() {
  const auto now = Clock::now();
  if (now < next_frame_ ||
      !is_frame_requested_.exchange(false, std::memory_order_acq_rel)) {
    return;
  }
  next_frame_ = std::max(next_frame_ + kFrameInterval, now);
  if (frame_handler_) {
    frame_handler_();
  }
}

double HostContext::SecondsToWait() const {
  if (!is_frame_requested_.load(std::memory_order_acquire)) {
    return kIdleSeconds;
  }
  const std::chrono::duration<double> wait = next_frame_ - Clock::now();
  return std::max(wait.count(), 0.0);
}

}  // namespace omniemu
}  // namespace xe
