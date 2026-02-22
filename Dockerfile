# OSXCross Docker image for cross-compiling TheGameJamTemplate
# Produces arm64 macOS (aarch64-apple-darwin) binaries from x86_64 Linux
#
# Build:
#   docker build -t thegamejam-osxcross:latest .
#
# Requires MacOSX15.5.sdk.tar.xz in the build context.
#
# NOTE: Uses Clang 19, not 18. Clang 18 has a known bug (LLVM #91362)
# that breaks Sol2's noexcept template instantiation. Fixed in Clang 19.

# Stage 1: Build OSXCross from source with our SDK
FROM ubuntu:24.04 AS osxcross-builder

ENV DEBIAN_FRONTEND=noninteractive

# Install Clang 19 explicitly (default 'clang' pulls 18 which has Sol2 bug)
RUN apt-get update && apt-get install -y \
    clang-19 \
    llvm-19-dev \
    libxml2-dev \
    uuid-dev \
    libssl-dev \
    bash \
    patch \
    make \
    tar \
    xz-utils \
    bzip2 \
    gzip \
    sed \
    cpio \
    libbz2-dev \
    zlib1g-dev \
    cmake \
    git \
    python3 \
    && rm -rf /var/lib/apt/lists/* \
    && update-alternatives --install /usr/bin/clang clang /usr/bin/clang-19 100 \
    && update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-19 100

RUN git clone --depth 1 https://github.com/tpoechtrager/osxcross.git /opt/osxcross

COPY MacOSX15.5.sdk.tar.xz /opt/osxcross/tarballs/

ENV UNATTENDED=1
ENV TARGET_DIR=/opt/osxcross/target
RUN cd /opt/osxcross && \
    OCDEBUG=1 ./build.sh

# Stage 2: Lean runtime image
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

# Install Clang 19 (not 18) to avoid LLVM #91362 Sol2 bug
RUN apt-get update && apt-get install -y \
    clang-19 \
    llvm-19 \
    cmake \
    ninja-build \
    ccache \
    git \
    python3 \
    pkg-config \
    libxml2-dev \
    file \
    && rm -rf /var/lib/apt/lists/* \
    && update-alternatives --install /usr/bin/clang clang /usr/bin/clang-19 100 \
    && update-alternatives --install /usr/bin/clang++ clang++ /usr/bin/clang++-19 100

COPY --from=osxcross-builder /opt/osxcross/target /opt/osxcross

ENV PATH="/opt/osxcross/bin:${PATH}"
ENV OSXCROSS_ROOT=/opt/osxcross
ENV MACOSX_DEPLOYMENT_TARGET=14.0
# OSXCross builds libxar.so into its own lib dir; the linker needs it at runtime
ENV LD_LIBRARY_PATH="/opt/osxcross/lib:${LD_LIBRARY_PATH}"

ENV CCACHE_DIR=/cache/ccache
ENV CCACHE_MAXSIZE=5G
ENV CCACHE_COMPRESS=1

RUN oa64-clang++ --version

WORKDIR /project

COPY build-in-container.sh /usr/local/bin/build-in-container.sh
RUN chmod +x /usr/local/bin/build-in-container.sh

ENTRYPOINT ["/usr/local/bin/build-in-container.sh"]
