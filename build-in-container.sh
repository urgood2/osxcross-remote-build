#!/usr/bin/env bash
set -euo pipefail

# Runs inside the Docker container to configure and build the project.

BUILD_DIR="/build"
PROJECT_DIR="/project"
TOOLCHAIN="${PROJECT_DIR}/tools/remote-build/toolchain-macos-arm64.cmake"
BUILD_TYPE="${BUILD_TYPE:-RelWithDebInfo}"
PARALLEL_JOBS="${PARALLEL_JOBS:-$(nproc)}"
TARGET="raylib-cpp-cmake-template"
# ASSETS_PATH_OVERRIDE: set to the Mac-side project assets path so the binary
# looks for assets on the host machine, not inside the Docker container.
ASSETS_PATH_OVERRIDE="${ASSETS_PATH_OVERRIDE:-}"

echo "=== OSXCross Remote Build ==="
echo "  Build type:  ${BUILD_TYPE}"
echo "  Jobs:        ${PARALLEL_JOBS}"
echo "  Toolchain:   ${TOOLCHAIN}"
echo "  Assets path: ${ASSETS_PATH_OVERRIDE:-<default>}"
echo "  ccache dir:  ${CCACHE_DIR:-not set}"
echo ""

echo "--- ccache stats (before) ---"
ccache -s 2>/dev/null | grep -E "(cache hit|cache miss|cache size)" || echo "  (no stats yet)"
echo ""

# Build extra CMake args
CMAKE_EXTRA_ARGS=""
if [ -n "${ASSETS_PATH_OVERRIDE}" ]; then
    CMAKE_EXTRA_ARGS="-DASSETS_PATH_OVERRIDE=${ASSETS_PATH_OVERRIDE}"
fi

# Configure (only if CMakeCache.txt is missing or toolchain changed)
if [ ! -f "${BUILD_DIR}/CMakeCache.txt" ]; then
    echo "=== Configuring (first run) ==="
    cmake -B "${BUILD_DIR}" -S "${PROJECT_DIR}" \
        -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="${TOOLCHAIN}" \
        -DCMAKE_BUILD_TYPE="${BUILD_TYPE}" \
        -DENABLE_UNIT_TESTS=OFF \
        -DTRACY_ENABLE=OFF \
        -DENABLE_POSTHOG=OFF \
        -DFETCHCONTENT_BASE_DIR=/cache/fetchcontent \
        ${CMAKE_EXTRA_ARGS}
else
    echo "=== Re-configuring (incremental) ==="
    cmake -B "${BUILD_DIR}" -S "${PROJECT_DIR}" ${CMAKE_EXTRA_ARGS}
fi

echo ""
echo "=== Building (${PARALLEL_JOBS} jobs) ==="
time cmake --build "${BUILD_DIR}" --target "${TARGET}" -j "${PARALLEL_JOBS}" --

BINARY="${BUILD_DIR}/${TARGET}"
if [ -f "${BINARY}" ]; then
    echo ""
    echo "=== Build successful ==="
    echo "  Binary: ${BINARY}"
    echo "  Size:   $(du -h "${BINARY}" | cut -f1)"
    file "${BINARY}" 2>/dev/null || true

    cp "${BINARY}" /output/${TARGET}
    echo "  Copied to /output/${TARGET}"
else
    echo ""
    echo "=== Build FAILED ==="
    echo "  Expected binary at: ${BINARY}"
    exit 1
fi

echo ""
echo "--- ccache stats (after) ---"
ccache -s 2>/dev/null | grep -E "(cache hit|cache miss|cache size)" || true
