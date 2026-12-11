
# syntax=docker/dockerfile:1.7
# UT2004-R36H: cross-build AMD64 (host) -> ARM64 (R36H/R36S, Mali-G31, GLES).
# O código-fonte do UT2004 vem DESTE repositório local (build context =
# raiz do fork), já com as correções R36H aplicadas nos fontes:
#   - OpenGLDrv/Src/OpenGLResource.cpp     transcodificação ETC2/RGB565/RGBA4
#   - OpenGLDrv/Src/OpenGLRenderDevice.cpp teto MaxTextureSize, recovery EGL
#   - CMakeLists.txt                       ucc_make só quando há TARGET UCC
#   - System/Default.ini                   Paths=../Scripts (layout do pacote)
# O SDL3 é o único componente externo clonado (libsdl-org, tag fixa),
# com o patch em patch_sdl.py aplicado na cópia local do fork.
# Use via ./build.sh (recomendado) ou docker buildx build diretamente.
FROM --platform=$BUILDPLATFORM ubuntu:24.04 AS build

ARG DEBIAN_FRONTEND=noninteractive
ARG BUILD_JOBS=4
ARG SDL_TAG=release-3.4.16
ARG METOOLKIT_COMMIT=2be04cb2cbe8ce7fdf3abbd2b87b01ced2ed011e
ARG TARGETPLATFORM

# ------------------------------------------------------------
# 1. Host tools (AMD64) + target development packages (ARM64)
# ------------------------------------------------------------
RUN set -eux; \
    test "$(dpkg --print-architecture)" = amd64; \
    dpkg --add-architecture arm64; \
    rm -f /etc/apt/sources.list; \
    rm -f /etc/apt/sources.list.d/*.sources; \
    rm -f /etc/apt/sources.list.d/*.list; \
    cat > /etc/apt/sources.list.d/ubuntu.sources <<'EOF'
Types: deb
URIs: http://archive.ubuntu.com/ubuntu
Suites: noble noble-updates noble-backports
Components: main universe restricted multiverse
Architectures: amd64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://security.ubuntu.com/ubuntu
Suites: noble-security
Components: main universe restricted multiverse
Architectures: amd64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: noble noble-updates noble-backports
Components: main universe restricted multiverse
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: http://ports.ubuntu.com/ubuntu-ports
Suites: noble-security
Components: main universe restricted multiverse
Architectures: arm64
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
EOF

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
      build-essential cmake ninja-build pkg-config git ca-certificates python3 \
      gcc-aarch64-linux-gnu g++-aarch64-linux-gnu binutils-aarch64-linux-gnu \
      zlib1g-dev:arm64 libvorbis-dev:arm64 libopenal-dev:arm64 \
      libbullet-dev:arm64 libbullet-extras-dev:arm64 libgles-dev:arm64 \
      libsquish-dev:arm64 libssl-dev:arm64 libcurl4-openssl-dev:arm64 \
      libspeexdsp-dev:arm64 libdrm-dev:arm64 libgbm-dev:arm64 libegl-dev:arm64 \
      libudev-dev:arm64 libinput-dev:arm64 libxkbcommon-dev:arm64 libgomp1:arm64 \
      nlohmann-json3-dev; \
    rm -rf /var/lib/apt/lists/*

# ------------------------------------------------------------
# 2. Assemble target ARM64 sysroot
# ------------------------------------------------------------
RUN set -eux; \
    mkdir -p /opt/aarch64-sysroot/usr /opt/aarch64-sysroot/lib; \
    cp -a /usr/include /opt/aarch64-sysroot/usr/; \
    mkdir -p /opt/aarch64-sysroot/usr/lib /opt/aarch64-sysroot/usr/share; \
    cp -a /usr/lib/aarch64-linux-gnu /opt/aarch64-sysroot/usr/lib/; \
    if [ -d /lib/aarch64-linux-gnu ]; then \
      cp -a /lib/aarch64-linux-gnu /opt/aarch64-sysroot/lib/; \
    fi; \
    if [ -d /usr/aarch64-linux-gnu ]; then \
      cp -a /usr/aarch64-linux-gnu/. /opt/aarch64-sysroot/usr/; \
    fi; \
    cp -a /usr/share/pkgconfig /opt/aarch64-sysroot/usr/share/ 2>/dev/null || true; \
    mkdir -p /opt/aarch64-sysroot/usr/share/cmake; \
    cp -a /usr/share/cmake/nlohmann_json \
          /opt/aarch64-sysroot/usr/share/cmake/; \
    test -f /opt/aarch64-sysroot/usr/share/cmake/nlohmann_json/nlohmann_jsonConfig.cmake; \
    test -f /opt/aarch64-sysroot/usr/include/nlohmann/json.hpp; \
    test -f /opt/aarch64-sysroot/usr/lib/aarch64-linux-gnu/libEGL.so; \
    test -f /opt/aarch64-sysroot/usr/lib/aarch64-linux-gnu/libGLESv2.so; \
    aarch64-linux-gnu-gcc -dumpmachine | grep -q aarch64

COPY linux-arm64-toolchain.cmake /opt/linux-arm64-toolchain.cmake

ENV PKG_CONFIG_SYSROOT_DIR=/opt/aarch64-sysroot
ENV PKG_CONFIG_LIBDIR=/opt/aarch64-sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:/opt/aarch64-sysroot/usr/share/pkgconfig:/opt/aarch64-sysroot/usr/lib/pkgconfig
ENV PKG_CONFIG_PATH=
ENV CMAKE_TOOLCHAIN_FILE=/opt/linux-arm64-toolchain.cmake

# ------------------------------------------------------------
# 3. Cross-compile SDL3 for ARM64
# ------------------------------------------------------------
WORKDIR /opt/src

RUN git clone --depth 1 --branch "${SDL_TAG}" \
    https://github.com/libsdl-org/SDL.git SDL

COPY patch_sdl.py /tmp/patch_sdl.py
RUN python3 /tmp/patch_sdl.py

# ------------------------------------------------------------
# 3.1. Cross-compiler and linker diagnostics
# ------------------------------------------------------------
RUN set -eux; \
    echo "=== COMPILER ==="; \
    aarch64-linux-gnu-gcc --version; \
    echo "=== TARGET ==="; \
    aarch64-linux-gnu-gcc -dumpmachine; \
    echo "=== LINKER ==="; \
    aarch64-linux-gnu-ld --version; \
    echo "=== SYSROOT ==="; \
    aarch64-linux-gnu-gcc --sysroot=/opt/aarch64-sysroot -print-sysroot; \
    echo "=== CRT FILES ==="; \
    aarch64-linux-gnu-gcc --sysroot=/opt/aarch64-sysroot -print-file-name=crt1.o; \
    aarch64-linux-gnu-gcc --sysroot=/opt/aarch64-sysroot -print-file-name=crti.o; \
    echo "=== LIBGCC ==="; \
    aarch64-linux-gnu-gcc --sysroot=/opt/aarch64-sysroot -print-file-name=libgcc.a; \
    echo "=== VERSION SCRIPT LINK TEST ==="; \
    printf '{ global: main; local: *; };\n' > /tmp/test.sym; \
    printf 'int main(void) { return 0; }\n' | \
    aarch64-linux-gnu-gcc --sysroot=/opt/aarch64-sysroot \
    -x c - -Wl,--version-script=/tmp/test.sym -o /tmp/test-link; \
    readelf -h /tmp/test-link | grep -E 'Class:|Machine:'

# ------------------------------------------------------------
# 3.2. SDL3 configuration and compilation
# ------------------------------------------------------------
RUN cmake -S SDL -B SDL/build -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE=/opt/linux-arm64-toolchain.cmake \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=/usr \
    -DCMAKE_STAGING_PREFIX=/opt/aarch64-sysroot/usr \
    -DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu \
    -DSDL_SHARED=ON -DSDL_STATIC=OFF \
    -DSDL_KMSDRM=ON -DSDL_KMSDRM_SHARED=ON \
    -DSDL_OPENGLES=ON -DSDL_OPENGL=OFF \
    -DSDL_X11=OFF -DSDL_WAYLAND=OFF \
    -DSDL_VULKAN=OFF -DSDL_RENDER=OFF -DSDL_GPU=OFF \
    -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_INSTALL_TESTS=OFF \
    -DSDL_UNIX_CONSOLE_BUILD=ON \
    && cmake --build SDL/build --parallel "${BUILD_JOBS}" \
    && cmake --install SDL/build

# ------------------------------------------------------------
# 4. UT2004 from this fork (local build context)
# ------------------------------------------------------------
WORKDIR /src

COPY . /src/UT2004

# O contexto de build pode trazer arquivos .git (inclusive o gitfile do
# submódulo metoolkit-karma), que são inúteis/errados dentro do container.
# Se o submódulo não foi inicializado no host (metoolkit-karma vazio),
# ele é clonado na revisão fixada do superprojeto.
RUN set -eux; \
    rm -rf /src/UT2004/.git /src/UT2004/metoolkit-karma/.git; \
    if [ ! -f /src/UT2004/metoolkit-karma/CMakeLists.txt ]; then \
      echo "metoolkit-karma vazio no contexto: clonando em ${METOOLKIT_COMMIT}"; \
      rm -rf /src/UT2004/metoolkit-karma; \
      git clone https://github.com/K-Adam/metoolkit-karma.git /src/UT2004/metoolkit-karma; \
      git -C /src/UT2004/metoolkit-karma checkout "${METOOLKIT_COMMIT}"; \
    fi; \
    test -f /src/UT2004/metoolkit-karma/CMakeLists.txt

WORKDIR /src/UT2004

# Fail fast: as correções R36H precisam estar aplicadas nos fontes do fork.
RUN set -eux; \
    grep -q "R36HEncodeETC2Block" OpenGLDrv/Src/OpenGLResource.cpp; \
    grep -q "R36HTextureMode" OpenGLDrv/Src/OpenGLResource.cpp; \
    grep -q "R36H_MAX_TEXTURE_SIZE" OpenGLDrv/Src/OpenGLRenderDevice.cpp; \
    grep -q "R36HEGLHasCurrentContext" OpenGLDrv/Src/OpenGLRenderDevice.cpp; \
    grep -q "Paths=../Scripts" System/Default.ini; \
    echo "R36H source patches verified in fork sources."

ENV CMAKE_PREFIX_PATH=/usr

RUN set -eux; \
    test -f /opt/aarch64-sysroot/usr/share/cmake/nlohmann_json/nlohmann_jsonConfig.cmake; \
    test -f /opt/aarch64-sysroot/usr/include/nlohmann/json.hpp; \
    echo "nlohmann_json CMake package and headers found in target sysroot."

# ------------------------------------------------------------
# 4.2. UT2004 configuration and compilation
# ------------------------------------------------------------
RUN cmake --preset linux64 \
      -DCMAKE_TOOLCHAIN_FILE=/opt/linux-arm64-toolchain.cmake \
      -DCMAKE_PREFIX_PATH=/usr \
    && cmake --build --preset linux64-release --parallel "${BUILD_JOBS}"

# ------------------------------------------------------------
# 5. Package and verify ARM64 output
# ------------------------------------------------------------
RUN set -eux; \
    mkdir -p /package/UT2004/System/lib; \
    cp -a build/linux64/System/. /package/UT2004/System/; \
    cp -a build/Scripts /package/UT2004/; \
    cp -a System/Default.ini /package/UT2004/System/Default.ini; \
    for d in Help Web KarmaData Foliage HDTextures; do \
      if [ -d "build/linux64/$d" ]; then \
        cp -a "build/linux64/$d" /package/UT2004/; \
      elif [ -d "$d" ]; then \
        cp -a "$d" /package/UT2004/; \
      fi; \
    done; \
    for f in /opt/aarch64-sysroot/usr/lib/aarch64-linux-gnu/libSDL3.so*; do \
      if [ -e "$f" ] || [ -L "$f" ]; then \
        cp -L "$f" "/package/UT2004/System/lib/$(basename "$f")"; \
      fi; \
    done; \
    find /package/UT2004 -type l \( -name '*.so' -o -name '*.so.*' \) -print | while IFS= read -r link; do \
      cp -L "$link" "$link.__realcopy"; \
      rm "$link"; \
      mv "$link.__realcopy" "$link"; \
    done; \
    test -s /package/UT2004/System/lib/libSDL3.so.0; \
    test -s /package/UT2004/System/Default.ini; \
    grep -q "Paths=../Scripts" /package/UT2004/System/Default.ini; \
    test -x /package/UT2004/System/ut2004-bin; \
    aarch64-linux-gnu-readelf -h /package/UT2004/System/ut2004-bin | grep -q 'Machine:.*AArch64'; \
    printf '%s\n' '#!/usr/bin/env bash' 'set -Eeuo pipefail' \
      'HERE="$(cd -- "$(dirname -- "$0")" && pwd)"' \
      'export LD_LIBRARY_PATH="$HERE/System/lib:/usr/lib/aarch64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"' \
      'export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-kmsdrm}"' \
      'if [ -n "${SDL_VIDEO_EGL_DRIVER:-}" ]; then export SDL_EGL_LIBRARY="$SDL_VIDEO_EGL_DRIVER"; fi' \
      'unset SDL_VIDEO_EGL_DRIVER' \
      'export SDL_EGL_LIBRARY="${SDL_EGL_LIBRARY:-/usr/lib/aarch64-linux-gnu/libEGL.so}"' \
      'export R36H_MAX_TEXTURE_SIZE="${R36H_MAX_TEXTURE_SIZE:-512}"' \
      'export R36H_TEXTURE_MODE="${R36H_TEXTURE_MODE:-etc2}"' \
      'cd "$HERE/System"' \
      'exec ./ut2004-bin "$@"' \
      > /package/UT2004/UT2004-R36H.sh; \
    chmod +x /package/UT2004/UT2004-R36H.sh; \
    printf '%s\n' \
      'UT2004-R36 (fork) - ARM64 R36H v8 (memory-optimized)' \
      'Cross-compiled on AMD64 host from local fork sources; target binaries are AArch64.' \
      'SDL3 KMSDRM + OpenGL ES; no X11/Wayland/Vulkan.' \
      'Texture RAM: MaxTextureSize capped (R36H_MAX_TEXTURE_SIZE, default 512); without GPU DXT, DXT textures are transcoded to ETC2 (opaque DXT1) or RGB565/RGBA4 instead of RGBA8 (R36H_TEXTURE_MODE=etc2|lowbpp|rgba8). Stale-EGL recovery in Lock() kept, without per-frame diagnostic logging.' \
      'SDL3 libraries are real copies, not symlinks. Firmware EGL/GLES/Mali/GBM/DRM are not included.' \
      > /package/UT2004/BUILD-R36H-GL-DIAG.txt

# ------------------------------------------------------------
# 6. Export package
# ------------------------------------------------------------
FROM scratch AS export
COPY --from=build /package/ /
