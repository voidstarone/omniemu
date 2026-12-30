# macXenos without a window, started by OmniEmu's libretro core.

add_executable(xenia-omniemu
  main.cc
  display_settings.cc
  game_host.cc
  host_context.cc
  host_link.cc
  link_audio_driver.cc
  link_audio_system.cc
  link_frame_sink.mm
  link_input_driver.cc
  offscreen_window.cc
  player_profiles.cc
  player_watch.cc
  relaunch.cc
  ${PROJECT_SOURCE_DIR}/src/xenia/app/host_cache_version.cc
)
# The libraries' place beside it, wherever the folder is put.
set_target_properties(xenia-omniemu PROPERTIES
  OUTPUT_NAME "macxenos"
  BUILD_WITH_INSTALL_RPATH ON
  INSTALL_RPATH "@executable_path"
)
target_link_libraries(xenia-omniemu PRIVATE
  xenia-apu
  xenia-apu-nop
  xenia-base
  xenia-core
  xenia-cpu
  xenia-cpu-backend-a64
  xenia-gpu
  xenia-gpu-metal
  xenia-gpu-metal-backend
  xenia-hid
  xenia-kernel
  xenia-patcher
  xenia-ui
  xenia-ui-metal
  xenia-vfs
  aes_128
  capstone
  fmt
  imgui
  libavcodec
  libavutil
  mspack
  snappy
  xxhash
  "-framework CoreFoundation"
)
xe_target_defaults(xenia-omniemu)
