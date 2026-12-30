# Builds ares' Super Nintendo, Mega Drive and Mega CD with our own shell.
# See build.sh, which fetches ARES and BSNES.
cmake_minimum_required(VERSION 3.28)
project(ares_libretro C CXX ASM)

foreach(folder ARES BSNES LIBRETRO)
  if(NOT IS_DIRECTORY "${${folder}}")
    message(FATAL_ERROR "${folder} is not a folder")
  endif()
endforeach()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_INTERPROCEDURAL_OPTIMIZATION_RELEASE ON)

set(ARES_NAME ares)
set(ARES_LEGAL_COPYRIGHT_SHORT "ares team")
set(ARES_WEBSITE ares-emu.net)
configure_file("${ARES}/ares/ares/ares.cpp.in" ares.cpp @ONLY)

add_library(chdr STATIC
  ${ARES}/thirdparty/libchdr/deps/lzma-25.01/src/LzmaDec.c
  ${ARES}/thirdparty/libchdr/deps/miniz-3.1.1/miniz.c
  ${ARES}/thirdparty/libchdr/deps/zstd-1.5.7/zstddeclib.c)
file(GLOB chdr_sources "${ARES}/thirdparty/libchdr/src/*.c")
target_sources(chdr PRIVATE ${chdr_sources})
target_include_directories(chdr PUBLIC
  ${ARES}/thirdparty/libchdr/include
  ${ARES}/thirdparty/libchdr/deps/lzma-25.01/include
  ${ARES}/thirdparty/libchdr/deps/miniz-3.1.1
  ${ARES}/thirdparty/libchdr/deps/zstd-1.5.7)
target_compile_definitions(chdr PRIVATE
  MINIZ_NO_ARCHIVE_APIS MINIZ_NO_DEFLATE_APIS MINIZ_NO_STDIO MINIZ_NO_TIME)

add_library(ares_core STATIC
  ${CMAKE_CURRENT_BINARY_DIR}/ares.cpp
  ${ARES}/ares/ares/memory/fixed-allocator.cpp
  ${ARES}/libco/libco.c
  ${ARES}/nall/nall/nall.cpp
  ${ARES}/nall/nall/sljitAllocator.cpp
  ${ARES}/thirdparty/qon/qon.cpp
  ${ARES}/thirdparty/sljit/sljit_src/sljitLir.c)
foreach(part
    processor/wdc65816 processor/spc700 processor/arm7tdmi processor/gsu processor/hg51b processor/upd96050
    processor/m68000 processor/z80 processor/sh2 processor/ssp1601 audio/sn76489 audio/ym2612 eeprom/m24c)
  get_filename_component(name ${part} NAME)
  target_sources(ares_core PRIVATE ${ARES}/ares/component/${part}/${name}.cpp)
endforeach()
foreach(part system controller cartridge memory cpu smp dsp ppu coprocessor expansion slot)
  target_sources(ares_core PRIVATE ${ARES}/ares/sfc/${part}/${part}.cpp)
endforeach()
target_sources(ares_core PRIVATE ${ARES}/ares/sfc/ppu-performance/ppu.cpp)
foreach(part bus cpu apu vdp opn2 m32x mcd system cartridge controller)
  target_sources(ares_core PRIVATE ${ARES}/ares/md/${part}/${part}.cpp)
endforeach()
target_include_directories(ares_core SYSTEM PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}
  ${CMAKE_CURRENT_SOURCE_DIR}/resources/include
  ${ARES} ${ARES}/ares ${ARES}/nall ${ARES}/thirdparty)
target_compile_definitions(ares_core PUBLIC
  ARES_LIBRETRO MIA_LIBRARY BUILD_RELEASE PROFILE_PERFORMANCE CORE_SFC CORE_MD ARES_ENABLE_CHD
  SLJIT_HAVE_CONFIG_PRE=1 SLJIT_HAVE_CONFIG_POST=1)
target_compile_options(ares_core PUBLIC
  -fwrapv -fno-strict-aliasing $<$<COMPILE_LANGUAGE:CXX>:-fno-char8_t> PRIVATE -w)
target_link_libraries(ares_core PUBLIC chdr)

add_library(chips STATIC
  chips/chips.cpp
  ${BSNES}/bsnes/sfc/coprocessor/cx4/cx4.cpp
  ${BSNES}/bsnes/sfc/coprocessor/dsp1/dsp1.cpp
  ${BSNES}/bsnes/sfc/coprocessor/dsp2/dsp2.cpp
  ${BSNES}/bsnes/sfc/coprocessor/dsp4/dsp4.cpp
  ${BSNES}/bsnes/sfc/coprocessor/st0010/st0010.cpp)
target_include_directories(chips PRIVATE chips ${BSNES})
# Without builtins the tables bsnes.patch computes are not worked out ahead of
# time, which would put them in the core as the chips had them.
target_compile_options(chips PRIVATE -fwrapv -fno-strict-aliasing -fno-builtin -w)

add_library(ares_libretro MODULE
  core/ares_libretro.cpp core/controls.cpp core/games.cpp core/machine.cpp core/mixer.cpp
  core/picture_mega_drive.cpp core/picture_super_nintendo.cpp
  resources/embedded.S resources/embedded.cpp)
target_include_directories(ares_libretro PRIVATE ${LIBRETRO})
target_compile_definitions(ares_libretro PRIVATE ARES_VERSION="${ARES_VERSION}")
set_source_files_properties(resources/embedded.S PROPERTIES COMPILE_OPTIONS "-I${ARES}")
set_target_properties(ares_libretro PROPERTIES PREFIX "" SUFFIX ".dylib")
target_compile_options(ares_libretro PRIVATE -Wall -Wextra)
target_link_libraries(ares_libretro PRIVATE ares_core chips "-framework Cocoa")
