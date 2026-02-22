# CMake toolchain file for cross-compiling to macOS arm64 via OSXCross
#
# This is used inside the Docker container. Do not use directly on macOS.
# Usage: cmake -DCMAKE_TOOLCHAIN_FILE=tools/remote-build/toolchain-macos-arm64.cmake ..

set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR arm64)

# OSXCross root (set by Docker environment)
if(NOT DEFINED ENV{OSXCROSS_ROOT})
    message(FATAL_ERROR "OSXCROSS_ROOT environment variable not set. Are you running inside the Docker container?")
endif()

set(OSXCROSS_ROOT $ENV{OSXCROSS_ROOT})

# Find the SDK — handle version differences gracefully
file(GLOB _sdk_candidates "${OSXCROSS_ROOT}/SDK/MacOSX*.sdk")
list(LENGTH _sdk_candidates _sdk_count)
if(_sdk_count EQUAL 0)
    message(FATAL_ERROR "No macOS SDK found in ${OSXCROSS_ROOT}/SDK/")
elseif(_sdk_count GREATER 1)
    # Pick the highest version
    list(SORT _sdk_candidates)
    list(GET _sdk_candidates -1 OSXCROSS_SDK)
else()
    list(GET _sdk_candidates 0 OSXCROSS_SDK)
endif()
message(STATUS "Using macOS SDK: ${OSXCROSS_SDK}")

# Find the target triple — handle version differences
file(GLOB _oa64_candidates "${OSXCROSS_ROOT}/bin/oa64-clang++")
if(NOT _oa64_candidates)
    message(FATAL_ERROR "oa64-clang++ not found in ${OSXCROSS_ROOT}/bin/")
endif()

# Discover the actual target triple from OSXCross
execute_process(
    COMMAND "${OSXCROSS_ROOT}/bin/oa64-clang++" -dumpmachine
    OUTPUT_VARIABLE OSXCROSS_TARGET_TRIPLE
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE _triple_result
)
if(NOT _triple_result EQUAL 0)
    # Fallback
    set(OSXCROSS_TARGET_TRIPLE "aarch64-apple-darwin24")
endif()
message(STATUS "OSXCross target triple: ${OSXCROSS_TARGET_TRIPLE}")

# Use OSXCross aarch64 (arm64) wrappers
set(CMAKE_C_COMPILER "${OSXCROSS_ROOT}/bin/oa64-clang")
set(CMAKE_CXX_COMPILER "${OSXCROSS_ROOT}/bin/oa64-clang++")
set(CMAKE_AR "${OSXCROSS_ROOT}/bin/${OSXCROSS_TARGET_TRIPLE}-ar" CACHE FILEPATH "Archiver")
set(CMAKE_RANLIB "${OSXCROSS_ROOT}/bin/${OSXCROSS_TARGET_TRIPLE}-ranlib" CACHE FILEPATH "Ranlib")

# install_name_tool may or may not exist
find_program(_install_name_tool
    NAMES "${OSXCROSS_TARGET_TRIPLE}-install_name_tool" install_name_tool
    PATHS "${OSXCROSS_ROOT}/bin"
    NO_DEFAULT_PATH
)
if(_install_name_tool)
    set(CMAKE_INSTALL_NAME_TOOL "${_install_name_tool}" CACHE FILEPATH "install_name_tool")
endif()

# Point to macOS SDK
set(CMAKE_OSX_SYSROOT "${OSXCROSS_SDK}")
set(CMAKE_OSX_ARCHITECTURES "arm64")
set(CMAKE_OSX_DEPLOYMENT_TARGET "14.0" CACHE STRING "Minimum macOS deployment target")

# Framework search path (for Raylib's Apple framework dependencies)
set(CMAKE_FRAMEWORK_PATH "${OSXCROSS_SDK}/System/Library/Frameworks" CACHE STRING "Framework search path")

# Find programs on the host (cmake, git, etc.)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
# Find libraries and headers only in the cross-compilation sysroot
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Platform identification
set(APPLE TRUE)
set(UNIX TRUE)

# Suppress try_run() — can't execute arm64 binaries on x86_64
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
