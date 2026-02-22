#!/usr/bin/env bash
set -euo pipefail

#
# remote-build.sh — Offload C++ compilation to VPS via OSXCross Docker
#
# Usage:
#   ./tools/remote-build/remote-build.sh              # Incremental build
#   ./tools/remote-build/remote-build.sh --clean       # Clean + full rebuild
#   ./tools/remote-build/remote-build.sh --release     # Release build
#   BUILD_TYPE=Debug ./tools/remote-build/remote-build.sh
#

# --- Configuration ---
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
PROJECT_NAME="raylib-cpp-cmake-template"

VPS_HOST="ubuntu@161.97.94.111"
VPS_SSH_KEY="${HOME}/.ssh/acfs_ed25519"
VPS_PROJECT_DIR="~/remote-build/TheGameJamTemplate"

DOCKER_IMAGE="thegamejam-osxcross:latest"
BUILD_TYPE="${BUILD_TYPE:-RelWithDebInfo}"
CLEAN=false

# --- Parse args ---
for arg in "$@"; do
    case "$arg" in
        --clean) CLEAN=true ;;
        --release) BUILD_TYPE="Release" ;;
        --debug) BUILD_TYPE="Debug" ;;
        --help|-h)
            echo "Usage: $0 [--clean] [--release] [--debug]"
            echo ""
            echo "  --clean     Remove build cache and do a full rebuild"
            echo "  --release   Build in Release mode (LTO enabled)"
            echo "  --debug     Build in Debug mode"
            echo ""
            echo "Environment:"
            echo "  BUILD_TYPE  Build type (default: RelWithDebInfo)"
            exit 0
            ;;
        *)
            echo "Unknown argument: ${arg}"
            echo "Use --help for usage info."
            exit 1
            ;;
    esac
done

SSH_CMD="ssh -i ${VPS_SSH_KEY} -o StrictHostKeyChecking=accept-new"
RSYNC_RSH="ssh -i ${VPS_SSH_KEY} -o StrictHostKeyChecking=accept-new"

echo "=== Remote Build: TheGameJamTemplate ==="
echo "  Project:    ${PROJECT_DIR}"
echo "  VPS:        ${VPS_HOST}"
echo "  Build type: ${BUILD_TYPE}"
echo "  Clean:      ${CLEAN}"
echo ""

# --- Step 1: rsync source to VPS ---
echo "--- [1/4] Syncing source to VPS ---"
SYNC_START=$(date +%s)

RSYNC_EXCLUDE="${SCRIPT_DIR}/rsync-exclude.txt"

rsync -az --delete \
    --exclude-from="${RSYNC_EXCLUDE}" \
    -e "${RSYNC_RSH}" \
    "${PROJECT_DIR}/" \
    "${VPS_HOST}:${VPS_PROJECT_DIR}/"

SYNC_END=$(date +%s)
echo "  Sync complete ($(( SYNC_END - SYNC_START ))s)."
echo ""

# --- Step 2: Clean if requested ---
if [ "${CLEAN}" = true ]; then
    echo "--- Cleaning build cache ---"
    ${SSH_CMD} ${VPS_HOST} "docker volume rm osxcross-build 2>/dev/null || true"
    echo "  Build cache cleared."
    echo ""
fi

# --- Step 3: Run Docker build on VPS ---
echo "--- [2/4] Building on VPS (Docker + OSXCross) ---"
BUILD_START=$(date +%s)

# Mac-side assets path baked into the binary so it finds assets at runtime
MAC_ASSETS_PATH="${PROJECT_DIR}/assets/"

# Use a heredoc with proper escaping for the remote script
${SSH_CMD} ${VPS_HOST} bash -s "${VPS_PROJECT_DIR}" "${BUILD_TYPE}" "${DOCKER_IMAGE}" "${MAC_ASSETS_PATH}" << 'REMOTE_EOF'
set -euo pipefail
VPS_PROJECT_DIR="$1"
BUILD_TYPE="$2"
DOCKER_IMAGE="$3"
MAC_ASSETS_PATH="$4"

# Expand tilde
VPS_PROJECT_DIR="${VPS_PROJECT_DIR/#\~/$HOME}"

mkdir -p ~/remote-build/output

docker volume create osxcross-build 2>/dev/null || true
docker volume create osxcross-ccache 2>/dev/null || true
docker volume create osxcross-fetchcontent 2>/dev/null || true

docker run --rm \
    -v "${VPS_PROJECT_DIR}:/project:ro" \
    -v osxcross-build:/build \
    -v osxcross-ccache:/cache/ccache \
    -v osxcross-fetchcontent:/cache/fetchcontent \
    -v ~/remote-build/output:/output \
    -e BUILD_TYPE="${BUILD_TYPE}" \
    -e PARALLEL_JOBS="$(nproc)" \
    -e ASSETS_PATH_OVERRIDE="${MAC_ASSETS_PATH}" \
    "${DOCKER_IMAGE}"
REMOTE_EOF

BUILD_END=$(date +%s)
echo "  Build complete ($(( BUILD_END - BUILD_START ))s)."
echo ""

# --- Step 4: Retrieve binary ---
echo "--- [3/4] Retrieving binary ---"

LOCAL_BUILD_DIR="${PROJECT_DIR}/build-remote"
mkdir -p "${LOCAL_BUILD_DIR}"

rsync -az \
    -e "${RSYNC_RSH}" \
    "${VPS_HOST}:~/remote-build/output/${PROJECT_NAME}" \
    "${LOCAL_BUILD_DIR}/${PROJECT_NAME}"

echo "  Binary saved to: ${LOCAL_BUILD_DIR}/${PROJECT_NAME}"
echo "  Size: $(du -h "${LOCAL_BUILD_DIR}/${PROJECT_NAME}" | cut -f1)"
echo ""

# --- Step 5: Ad-hoc code sign ---
echo "--- [4/4] Code signing ---"

if command -v codesign &>/dev/null; then
    codesign -s - -f "${LOCAL_BUILD_DIR}/${PROJECT_NAME}" 2>/dev/null && \
        echo "  Signed (ad-hoc via codesign)." || {
        echo "  codesign failed, removing quarantine attribute instead..."
        xattr -cr "${LOCAL_BUILD_DIR}/${PROJECT_NAME}"
        echo "  Quarantine removed via xattr."
    }
else
    echo "  codesign not found (not on macOS?). Skipping."
fi

echo ""

# --- Done ---
TOTAL_END=$(date +%s)
TOTAL_TIME=$(( TOTAL_END - SYNC_START ))

echo "=== Build complete (total: ${TOTAL_TIME}s) ==="
echo ""
echo "  Binary: ${LOCAL_BUILD_DIR}/${PROJECT_NAME}"
echo "  Run:    cd ${PROJECT_DIR} && ${LOCAL_BUILD_DIR}/${PROJECT_NAME}"
echo ""

file "${LOCAL_BUILD_DIR}/${PROJECT_NAME}"
