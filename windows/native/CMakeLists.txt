# 原生音频引擎 DLL（不使用 Flutter 插件机制；由顶层 CMake 直接引入）
add_library(midi_waterfall_native SHARED
  mw_audio.c
  mw_midi.c
  mw_hand3d.c
  tsf_impl.c
  miniaudio_impl.c
)

set_target_properties(midi_waterfall_native PROPERTIES
  C_STANDARD 11
  C_STANDARD_REQUIRED ON
  RUNTIME_OUTPUT_DIRECTORY "$<TARGET_FILE_DIR:${BINARY_NAME}>"
)

target_link_libraries(midi_waterfall_native PRIVATE winmm)

target_include_directories(midi_waterfall_native PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/third_party")
target_compile_definitions(midi_waterfall_native PRIVATE _CRT_SECURE_NO_WARNINGS)

if(MSVC)
  target_compile_options(midi_waterfall_native PRIVATE /W3)
  target_compile_options(midi_waterfall_native PRIVATE /utf-8)
endif()

install(TARGETS midi_waterfall_native
  RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
