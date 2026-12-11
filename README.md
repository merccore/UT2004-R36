# UT2004-R36 — Unreal Tournament 2004 for RK3326 handheld consoles

**English** | [Português (Brasil)](README.pt-BR.md)

A port of **Unreal Tournament 2004** (build 3369, the *Modernized* project
by [K-Adam](https://github.com/K-Adam/UT2004)) for Linux ARM64 handheld
consoles with an **RK3326 + Mali-G31 GPU**, such as the **R36H** and
**R36S**, running **SDL3/KMSDRM + OpenGL ES** directly on the firmware's
Mali driver (dArkOSen and derivatives) — no X11, Wayland or Vulkan.

> This repository is a fork focused on those consoles. For the original
> platforms (Windows, desktop Linux, macOS, Android, web), use the
> [upstream](https://github.com/K-Adam/UT2004) project.

## Target hardware

| Item | Specification |
|---|---|
| SoC | Rockchip RK3326 (4× Cortex-A35) |
| GPU | Mali-G31, OpenGL ES 3.2 |
| RAM | ~1 GB shared (≈895 MB usable by the system) |
| Screen | 640×480 |
| Video/sound | KMS/DRM + OpenAL (firmware driver) |

**The game content is not in this repository or in the build.** You need a
retail UT2004 **build 3369** installation (the latest official version,
patch 3369) already present on the console (maps, textures, sounds,
music, etc.) — the build only produces the binaries and scripts, and was
made for the original files of that version. See "Installing on the
console" below before copying anything.

## What works

- Menu, classic game modes and **Onslaught** (the mode that used to die
  out of memory when loading maps like ONS-Torlan).
- AMD64 → ARM64 cross-compilation via Docker, with no ARM emulation needed
  on the PC.

## Why this fork exists (changes relative to upstream)

The central problem was **memory**: the Mali-G31 does not expose DXT
compression, so the renderer decompressed every DXT texture and stored it
as permanent RGBA8 (**4 bytes/pixel** on the GPU — memory the kernel
cannot reclaim). On Onslaught maps this exhausted the ~900 MB and the
OOM killer closed the game (exit 137) during texture precaching. On top
of that, the GPU-reported texture size limit (8192) made the engine
upload textures at their largest mip even on a 640×480 screen.

Fixes applied in the sources (not as build-time patches, except SDL):

1. **Texture transcoding without DXT** (`OpenGLDrv/Src/OpenGLResource.cpp`):
   - Opaque DXT1 → **ETC2 RGB** (`GL_COMPRESSED_RGB8_ETC2`, native to the
     Mali-G31 in GLES3): 0.5 bytes/pixel — 8× less than RGBA8.
   - 1-bit-alpha DXT1, DXT3 and DXT5 → **RGBA4** (2 bytes/pixel).
   - Everything else keeps the upstream path.
2. **Texture size cap** (`OpenGLRenderDevice.cpp`): `MaxTextureSize`
   limited to 512 by default (larger mips are dropped at upload). On a
   1024×1024 texture the combined saving reaches ~32×.
3. **Stale EGL context recovery** (`OpenGLRenderDevice.cpp`): if SDL's
   internal cache says the context is current but
   `eglGetCurrentContext()` returns NULL (the cause of an old black
   screen), `Lock()` performs a real unbind/rebind. Silent, no per-frame
   logging.
4. **MSAA fallback**: if the multisample framebuffer is incomplete on the
   driver, it is discarded and the game renders into the plain
   framebuffer (no black screen).
5. **SDL3**: in the KMSDRM ES3→ES2 EGL initialization fallback, unload the
   half-initialized EGL library before retrying (`patch_sdl.py`, applied
   by the `Dockerfile` to the local SDL copy).
6. **Package layout**: `System/Default.ini` uses `Paths=../Scripts/*.u`
   (the scripts live in `UT2004/Scripts`, next to `System/`), and the
   CMake `ucc_make` target is only defined when the `UCC` target exists
   (the cross-compiled binary cannot run on the build host).

License: same as upstream, **MPL-2.0** (see `LICENSE`).

## Building

Prerequisites on the build PC:

- **Docker** (Docker Desktop on Windows, always with Linux containers;
  no ARM64 emulation needed) or Docker Engine on Linux.
- Git (and, on Windows, PowerShell; on Linux/macOS/WSL/Git Bash, bash).

First time only, initialize the submodule (the rest of the tree comes
along with the clone):

```sh
git submodule update --init
```

(If you forget, the `Dockerfile` clones `metoolkit-karma` at the
superproject's pinned revision automatically.)

### Windows (PowerShell)

```powershell
.\build.ps1
# useful parameters:
.\build.ps1 -BuildJobs 8
.\build.ps1 -OutputDirectory C:\temp\ut2004-build
```

### Linux / macOS / WSL / Git Bash

```sh
./build.sh
# useful parameters:
./build.sh /path/to/the/output
BUILD_JOBS=8 ./build.sh
```

What happens: an AMD64 container assembles an ARM64 sysroot, builds SDL3
(KMSDRM + OpenGL ES, no X11/Wayland/Vulkan) and then this fork with the
fixes above, through the cross toolchain
(`linux-arm64-toolchain.cmake`). The result lands in **`./dist/UT2004/`**:

| Folder/file in `dist/UT2004/` | Contents |
|---|---|
| `System/` | AArch64 binaries (`ut2004-bin`, `.so` modules), `libSDL3` in `System/lib/`, and the `.ini` files |
| `Scripts/` | Compiled script packages (`.u`) |
| `Help/`, `Web/`, `KarmaData/`, `Foliage/`, `HDTextures/` | Auxiliary game data |
| `UT2004-R36H.sh` | Launcher (sets `LD_LIBRARY_PATH`, the KMSDRM driver and the R36H variables) |
| `BUILD-R36H-GL-DIAG.txt` | Build version and summary |

The first build takes ~10–20 minutes; later ones reuse the Docker cache.
The output folder must be empty (delete `dist/` or pass another folder
as an argument).

## Installing on the console (copy it right)

> ⚠️ **Do not replace the whole game folder.** The build does **not**
> contain the game data (maps, textures, sounds, music, meshes…). The
> right way is to **overlay** (`dist/UT2004/` → `/roms2/ports/UT2004/`),
> preserving what is already there. The original game files must be from
> **build 3369** (other languages layered on top are fine as long as the
> base is 3369); mixing files from other builds can break script
> packages and GUID/version references.

1. **Back up** the current game folder on the console
   (`/roms2/ports/UT2004`), especially `System/UT2004.ini` and
   `System/User.ini` (your settings and control configs live there).
2. Copy the **contents** of `dist/UT2004/` **over**
   `/roms2/ports/UT2004/`. If the file manager asks, choose
   merge/overwrite — never "replace the folder".
   Folders that do **not** come from the build and must stay intact:
   `Maps`, `Textures`, `Sounds`, `Music`, `Animations`,
   `StaticMeshes`, `Speech`, `Save`.
3. If the copy overwrote `System/UT2004.ini`/`User.ini`, restore them
   from the backup. **`System/Default.ini` must stay the build's**
   (it is the one pointing at `../Scripts`).
4. If your port uses its own launcher (e.g. PortMaster), you can keep
   it: just add the two environment lines from the package's
   `UT2004-R36H.sh` to it (or simply use the package's launcher).
5. Copies made from Windows (SMB/card) lose the execute bit. On the
   console, once (SSH or terminal):

   ```sh
   cd /roms2/ports/UT2004
   chmod +x UT2004-R36H.sh System/ut2004-bin System/ucc-bin 2>/dev/null
   find System -maxdepth 2 -name '*.so*' -exec chmod +x {} +
   ```

6. Launch the game from the port shortcut, as before.

## Configuration (environment variables)

Set with defaults in the launcher; the environment takes precedence, so
editing `UT2004-R36H.sh` is enough to tweak them without rebuilding:

| Variable | Default | Effect |
|---|---|---|
| `R36H_MAX_TEXTURE_SIZE` | `512` | Largest texture mip uploaded to the GPU. `1024` = sharper but more RAM; `256` = more headroom on huge maps; `0` = no cap (Mali limit). |
| `R36H_TEXTURE_MODE` | `etc2` | `etc2` = ETC2 for opaque DXT1 + RGBA4 for alpha; `lowbpp` = RGB565/RGBA4 for everything; `rgba8` = legacy (uses ~8× more RAM, comparison/debug only). |

The in-game graphics options (resolution scale, effects) detect the
Mali-G31 as a weak GPU on first run and start reduced — no need to touch
the options before the first test.

## Testing and follow-up

- Go straight to an **Onslaught** map (e.g. ONS-Torlan). Loading is
  **slower than on a PC** (ETC2 transcoding runs on the RK3326 CPU) —
  that is expected; big maps can take minutes.
- In the game log (`System/UT2004.log` / launcher log) you should see
  `max texture 512` and `R36H texture mode 2`. If it shows `mode 0`,
  the launcher is not exporting `R36H_TEXTURE_MODE=etc2`.
- Compare memory use between runs via the system log / launcher
  diagnostics: with v8 the Torlan peak stays well below the ~800 MB
  that caused the OOM previously.

## Common problems

- **Closes by itself while loading a map (exit 137/OOM):** confirm
  `R36H_TEXTURE_MODE=etc2`, close other open apps and, if it persists on
  a very large map, lower `R36H_MAX_TEXTURE_SIZE=256`.
- **Black screen on start:** check that `System/OpenGLDrv.so` is the new
  build's (the EGL recovery wired into `Lock()` logs `stale EGL context
  recovery` at most a few times). Reinstall by overlaying the package
  and check the permissions from step 5 above.
- **Very blurry textures:** raise `R36H_MAX_TEXTURE_SIZE=1024`
  (costs RAM). `lowbpp` is less sharp than `etc2` on smooth surfaces.
- **`Output folder not empty`:** delete `dist/` or pass another folder
  (`-OutputDirectory` / a `build.sh` argument).
- **Docker not responding:** open Docker Desktop and wait for the engine
  to be ready; on Windows use Linux containers (do not enable ARM64
  emulation).
- **`dlerror: ... alcReopenDeviceSOFT` lines in the log:** harmless
  (newer-OpenAL symbols missing from the firmware library); audio works.

## Layout (this port's files)

In the fork root:

```
Dockerfile                    full build (ARM64 sysroot + SDL3 + this fork)
build.sh / build.ps1          build shortcuts (default output: ./dist)
linux-arm64-toolchain.cmake   AMD64 → AArch64 cross-compile toolchain
patch_sdl.py                  minimal SDL3 patch (EGL ES3→ES2 fallback)
.dockerignore                 keeps .git and ./dist out of the context
```

Sources changed relative to upstream: `OpenGLDrv/Src/OpenGLResource.cpp`,
`OpenGLDrv/Src/OpenGLRenderDevice.cpp`, `CMakeLists.txt` (`ucc_make`
guard) and `System/Default.ini` (package paths).

## Credits

- [UT2004 Modernized](https://github.com/K-Adam/UT2004) (K-Adam and
  contributors) — the port itself, SDL3, OpenGL ES, Bullet/Karma.
- [SDL3](https://github.com/libsdl-org/SDL) — libsdl-org.
- Unaffiliated with Epic Games; game content not included.
