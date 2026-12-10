# puikit-shaderc: glslang and SPIRV-Cross, statically linked into one shared
# library whose only exports are the pks_ functions (shim/puikit_shaderc.h).
# The sources come from sources.json, unpacked by the platform's build script
# and passed in as GLSLANG_DIR and SPIRV_CROSS_DIR.
cmake_minimum_required(VERSION 3.22)
project(puikit_shaderc CXX C)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(BUILD_SHARED_LIBS OFF)
# Windows: the C++ runtime linked in everywhere (it must match across the
# static libraries), so the DLL needs nothing installed beside it.
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

if(NOT GLSLANG_DIR OR NOT SPIRV_CROSS_DIR OR NOT SPIRV_CROSS_VERSION)
  message(FATAL_ERROR "GLSLANG_DIR, SPIRV_CROSS_DIR and SPIRV_CROSS_VERSION are required")
endif()

# glslang: the compiler only - no SPIRV-Tools (the optimizer, which the
# command-line tool runs only when asked to), no HLSL input, no executables.
set(ENABLE_OPT OFF CACHE BOOL "" FORCE)
set(ENABLE_HLSL OFF CACHE BOOL "" FORCE)
set(ENABLE_GLSLANG_BINARIES OFF CACHE BOOL "" FORCE)
set(ENABLE_GLSLANG_JS OFF CACHE BOOL "" FORCE)
set(ENABLE_PCH OFF CACHE BOOL "" FORCE)
set(GLSLANG_TESTS OFF CACHE BOOL "" FORCE)
set(GLSLANG_ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
set(BUILD_EXTERNAL OFF CACHE BOOL "" FORCE)
add_subdirectory(${GLSLANG_DIR} glslang EXCLUDE_FROM_ALL)

# SPIRV-Cross: the C++ API of the targets PuiKit asks for.
set(SPIRV_CROSS_SHARED OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_STATIC ON CACHE BOOL "" FORCE)
set(SPIRV_CROSS_CLI OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_ENABLE_TESTS OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_ENABLE_CPP OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_ENABLE_C_API OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_ENABLE_UTIL OFF CACHE BOOL "" FORCE)
set(SPIRV_CROSS_SKIP_INSTALL ON CACHE BOOL "" FORCE)
set(SPIRV_CROSS_FORCE_PIC ON CACHE BOOL "" FORCE)
add_subdirectory(${SPIRV_CROSS_DIR} spirv-cross EXCLUDE_FROM_ALL)

add_library(puikit-shaderc SHARED shim/puikit_shaderc.cpp)
target_compile_definitions(puikit-shaderc PRIVATE
  PKS_SPIRV_CROSS_VERSION="${SPIRV_CROSS_VERSION}")
target_link_libraries(puikit-shaderc PRIVATE
  glslang glslang-default-resource-limits SPIRV
  spirv-cross-msl spirv-cross-hlsl spirv-cross-glsl spirv-cross-reflect spirv-cross-core)
if(APPLE)
  set_target_properties(puikit-shaderc PROPERTIES INSTALL_NAME_DIR "@rpath")
  target_link_options(puikit-shaderc PRIVATE
    "-Wl,-exported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/shim/exports.txt" "-Wl,-dead_strip")
endif()
