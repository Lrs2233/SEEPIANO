cmake_minimum_required(VERSION 3.22.1)
project(midi_waterfall_native LANGUAGES C)

# 复用 Windows 版的同一套 C 音频引擎（miniaudio + TinySoundFont + stb_vorbis）。
set(MW_NATIVE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../windows/native")

add_library(midi_waterfall_native SHARED
    "${MW_NATIVE_DIR}/mw_audio.c"
    "${MW_NATIVE_DIR}/mw_hand3d.c"
    "${MW_NATIVE_DIR}/tsf_impl.c"
    "${MW_NATIVE_DIR}/miniaudio_impl.c")

target_include_directories(midi_waterfall_native PRIVATE
    "${MW_NATIVE_DIR}"
    "${MW_NATIVE_DIR}/third_party")

target_compile_options(midi_waterfall_native PRIVATE -O3 -Wall -Wno-unused-function)

find_library(log-lib log)
target_link_libraries(midi_waterfall_native PRIVATE ${log-lib} m)
