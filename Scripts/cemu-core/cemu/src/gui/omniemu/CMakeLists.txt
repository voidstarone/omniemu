add_library(CemuOmniEmuGui STATIC
  ConsoleStorage.cpp
  ConsoleStorage.h
  LinkAudio.cpp
  LinkAudio.h
  LinkController.cpp
  LinkController.h
  LinkPictureTarget.cpp
  LinkPictureTarget.h
  LinkedCemu.cpp
  LinkedCemu.h
  PlayerWatch.cpp
  PlayerWatch.h
  ProcessPause.cpp
  ProcessPause.h
  Seats.cpp
  Seats.h
  TitleLauncher.cpp
  TitleLauncher.h
  WindowSystem.cpp
  link_layout.h
)

cemu_use_precompiled_header(CemuOmniEmuGui)

target_include_directories(CemuOmniEmuGui PUBLIC "../" "../interface")

target_link_libraries(CemuOmniEmuGui PRIVATE
  CemuCommon
  CemuCafe
  CemuComponents
  CemuAudio
  CemuInput
  CemuConfig
  CemuResource
  pugixml::pugixml
  # which wxWidgets brings along otherwise
  "-framework AppKit"
  "-framework Foundation"
  "-framework IOKit"
  "-framework Metal"
  "-framework QuartzCore"
)
