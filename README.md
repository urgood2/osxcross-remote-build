# OSXCross Remote Build

Cross-compile C++ projects for **macOS arm64** from a **Linux x86_64 VPS** using [OSXCross](https://github.com/tpoechtrager/osxcross) inside Docker.

## What This Does

```
Mac (arm64)                    VPS (x86_64 Linux)
┌─────────────┐   rsync src   ┌──────────────────────────┐
│ Source code  │ ────────────> │ Docker: OSXCross + Clang │
│             │               │ Cross-compile to arm64   │
│ Run binary  │ <──────────── │ Mach-O arm64 executable  │
│ with assets │   rsync bin   └──────────────────────────┘
└─────────────┘
```

1. **rsync** source code to VPS (excludes .git, assets, media)
2. **Docker** container cross-compiles using OSXCross (Clang 19 + Ninja)
3. **rsync** the Mach-O arm64 binary back to Mac
4. **codesign** ad-hoc so macOS runs it
5. Run the binary locally with your assets directory

## Why

- Offload long C++ builds to a beefy VPS (18+ cores, 94GB RAM)
- Keep working on your Mac while the VPS compiles
- Incremental builds via Docker volumes (ccache + CMake build cache + FetchContent cache)
- No Xcode required on VPS — only needs the macOS SDK tarball

## Prerequisites

- **Mac**: macOS with command line tools installed
- **VPS**: Ubuntu 24.04 with Docker installed
- **SSH**: Key-based SSH access to VPS
- **macOS SDK**: `MacOSX*.sdk.tar.xz` (see [Packaging the SDK](#packaging-the-sdk))

## Quick Start

### 1. Package the macOS SDK

On your Mac:

```bash
SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk"
# or: SDK_PATH="$(xcrun --show-sdk-path)"

tar -cJf MacOSX15.5.sdk.tar.xz -C "$(dirname "$SDK_PATH")" "$(basename "$SDK_PATH")"
```

### 2. Upload SDK and build Docker image

```bash
# Upload SDK to VPS
scp MacOSX15.5.sdk.tar.xz user@vps:~/remote-build/docker-context/

# Upload Dockerfile and build script
scp Dockerfile build-in-container.sh user@vps:~/remote-build/docker-context/

# SSH to VPS and build image
ssh user@vps "cd ~/remote-build/docker-context && docker build -t thegamejam-osxcross:latest ."
```

The first Docker build takes 10-30 minutes (builds OSXCross from source). Subsequent rebuilds use cached layers.

### 3. Configure `remote-build.sh`

Edit the configuration section at the top of `remote-build.sh`:

```bash
VPS_HOST="user@your-vps-ip"
VPS_SSH_KEY="${HOME}/.ssh/your_key"
VPS_PROJECT_DIR="~/remote-build/YourProject"
DOCKER_IMAGE="thegamejam-osxcross:latest"
PROJECT_NAME="your-cmake-target"
```

### 4. Run

```bash
./remote-build.sh              # Incremental build (RelWithDebInfo)
./remote-build.sh --clean      # Clean + full rebuild
./remote-build.sh --release    # Release build
./remote-build.sh --debug      # Debug build
```

## Files

| File | Purpose |
|------|---------|
| `Dockerfile` | Two-stage Docker image: OSXCross builder + lean runtime |
| `toolchain-macos-arm64.cmake` | CMake toolchain for arm64 macOS cross-compilation |
| `build-in-container.sh` | Runs inside Docker: CMake configure + Ninja build |
| `rsync-exclude.txt` | Controls which files get synced to VPS |
| `remote-build.sh` | Mac-side orchestration script |

## Architecture

### Docker Image (Two-Stage)

**Stage 1 — Builder** (discarded after build):
- Ubuntu 24.04 + Clang 19 + all build dependencies
- Clones OSXCross, builds cross-compilation toolchain from source
- Produces `/opt/osxcross/target/` with compilers, linker, SDK

**Stage 2 — Runtime** (the actual image):
- Ubuntu 24.04 + Clang 19 + CMake + Ninja + ccache
- Copies `/opt/osxcross/target/` from Stage 1
- Sets `LD_LIBRARY_PATH` for OSXCross's bundled `libxar.so`
- Entrypoint: `build-in-container.sh`

### Docker Volumes (Persistent)

| Volume | Purpose |
|--------|---------|
| `osxcross-build` | CMake build directory (object files, linked binary) |
| `osxcross-ccache` | Compiler cache (5GB max, compressed) |
| `osxcross-fetchcontent` | CMake FetchContent downloads |

These persist between builds for fast incremental compilation.

### CMake Toolchain

The toolchain file:
- Sets `CMAKE_SYSTEM_NAME=Darwin`, `CMAKE_SYSTEM_PROCESSOR=arm64`
- Auto-discovers SDK path and target triple from OSXCross
- Points compilers to `oa64-clang` / `oa64-clang++`
- Sets `CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY` (can't run arm64 on x86_64)
- Configures framework search paths for Apple framework dependencies

### ASSETS_PATH Override

Cross-compiled binaries need to find assets on the Mac, not inside Docker. The build system supports `ASSETS_PATH_OVERRIDE`:

```cmake
# In your CMakeLists.txt, add before your existing ASSETS_PATH logic:
if(DEFINED ASSETS_PATH_OVERRIDE)
    message(STATUS "Using ASSETS_PATH override: ${ASSETS_PATH_OVERRIDE}")
    target_compile_definitions(${PROJECT_NAME} PUBLIC
        ASSETS_PATH="${ASSETS_PATH_OVERRIDE}")
elseif(...)
    # ... existing logic
endif()
```

`remote-build.sh` automatically passes your Mac-side assets path.

## Known Issues and Solutions

### Clang 18 Sol2 Bug

Clang 18 has a known bug ([LLVM #91362](https://github.com/llvm/llvm-project/issues/91362)) that breaks Sol2's noexcept template instantiation. This Dockerfile uses **Clang 19** to avoid it. If you don't use Sol2, Clang 18 may work fine.

### rsync CMakeLists.txt Exclusion

The `rsync-exclude.txt` uses `- *.txt` to exclude text files, but `CMakeLists.txt` must be preserved. The include rules (`+ CMakeLists.txt`, `+ */`) **must come before** the `- *.txt` exclude. rsync processes rules top-to-bottom.

### libxar.so.1 Missing

OSXCross builds `libxar.so` into `/opt/osxcross/lib/`. The linker needs it at runtime. The Dockerfile sets `LD_LIBRARY_PATH="/opt/osxcross/lib"` to handle this. If you see `libxar.so.1: cannot open shared object file`, check this env var.

## Adapting for Your Project

1. **Change the target name** in `build-in-container.sh` (`TARGET="your-cmake-target"`)
2. **Edit `rsync-exclude.txt`** to match your project structure
3. **Edit `remote-build.sh`** configuration section (VPS host, SSH key, project dirs)
4. **Add `ASSETS_PATH_OVERRIDE`** support to your `CMakeLists.txt` if needed
5. **Update `build-in-container.sh`** CMake flags (`-DENABLE_UNIT_TESTS=OFF` etc.) for your project

## Performance

Tested with TheGameJamTemplate (~150K LOC C++, 342 translation units):

| Metric | Value |
|--------|-------|
| First build (clean) | ~10 minutes |
| Incremental (few files changed) | ~1-2 minutes |
| Binary size | 57 MB |
| rsync source sync | ~30 seconds |
| rsync binary retrieval | ~10 seconds |
| Total pipeline | ~11 minutes (clean) |

VPS: 18 cores, 94GB RAM. Your mileage will vary.

## License

MIT
