// Copyright 2026 OmniEmu
// SPDX-License-Identifier: BSD-3-Clause

#include "xenia/omniemu/display_settings.h"

#include <string>

#include "xenia/base/cvar.h"
#include "xenia/gpu/command_processor.h"
#include "xenia/gpu/graphics_system.h"
#include "xenia/ui/presenter.h"

// By the names they have in macXenos's own window.
DEFINE_string(
    postprocess_antialiasing, "",
    "Anti-aliasing of the finished picture: none, fxaa, fxaa_extreme.",
    "Display");
DEFINE_string(postprocess_scaling_and_sharpening, "metalfx",
              "How the finished picture is enlarged: bilinear, cas, fsr, "
              "metalfx.",
              "Display");

namespace xe {
namespace omniemu {

namespace {

using PaintConfig = ui::Presenter::GuestOutputPaintConfig;
using PostEffect = gpu::CommandProcessor::SwapPostEffect;

PaintConfig::Effect ScalingEffect(const std::string& name) {
  if (name == "cas") {
    return PaintConfig::Effect::kCas;
  }
  if (name == "fsr") {
    return PaintConfig::Effect::kFsr;
  }
  if (name == "metalfx") {
    return PaintConfig::Effect::kMetalFxSpatial;
  }
  return PaintConfig::Effect::kBilinear;
}

PostEffect AntialiasingEffect(const std::string& name) {
  if (name == "fxaa") {
    return PostEffect::kFxaa;
  }
  if (name == "fxaa_extreme") {
    return PostEffect::kFxaaExtreme;
  }
  return PostEffect::kNone;
}

}  // namespace

void DisplaySettings::Apply() {
  gpu::GraphicsSystem* graphics = emulator_.graphics_system();
  if (!graphics) {
    return;
  }
  if (auto* command_processor = graphics->command_processor()) {
    command_processor->SetDesiredSwapPostEffect(
        AntialiasingEffect(cvars::postprocess_antialiasing));
  }
  if (auto* presenter = graphics->presenter()) {
    PaintConfig config;
    config.SetAllowOverscanCutoff(true);
    config.SetEffect(ScalingEffect(cvars::postprocess_scaling_and_sharpening));
    config.SetDither(true);
    config.SetLetterbox(true);
    presenter->SetGuestOutputPaintConfigFromUIThread(config);
  }
}

}  // namespace omniemu
}  // namespace xe
