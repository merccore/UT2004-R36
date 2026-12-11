#!/usr/bin/env bash
# UT2004 Modernized - PortMaster launcher for R36H / dArkOSen / ARM64.
# Install as /roms/ports/UT2004.sh with the game folder at /roms/ports/UT2004.
# The game reads the pad natively through SDL3; PortMaster supplies the SDL mapping.

set +e

SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null)"
[ -n "$SCRIPT_PATH" ] || SCRIPT_PATH="$0"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" 2>/dev/null && pwd)"
[ -n "$SCRIPT_DIR" ] || SCRIPT_DIR="$(pwd)"

if [ -x "$SCRIPT_DIR/System/ut2004-bin" ]; then
    GAMEDIR="$SCRIPT_DIR"
elif [ -x "$SCRIPT_DIR/UT2004/System/ut2004-bin" ]; then
    GAMEDIR="$SCRIPT_DIR/UT2004"
elif [ -x "$SCRIPT_DIR/ut2004/System/ut2004-bin" ]; then
    GAMEDIR="$SCRIPT_DIR/ut2004"
else
    GAMEDIR="$SCRIPT_DIR/UT2004"
fi

SYSTEMDIR="$GAMEDIR/System"
LIBDIR="$SYSTEMDIR/lib"
GAMEBIN="$SYSTEMDIR/ut2004-bin"
CONFDIR="$GAMEDIR/conf"
LOGFILE="$GAMEDIR/log.txt"
PREVLOG="$GAMEDIR/log.previous.txt"
RUNTIMELOG="$GAMEDIR/runtime.log"
PREVRUNTIME="$GAMEDIR/runtime.previous.log"
MEMORYLOG="$GAMEDIR/memory-diagnostics.txt"
KERNELLOG="$GAMEDIR/kernel-oom-diagnostics.txt"
UNREALHOME="$HOME/.ut2004"
UNREALLOG="$UNREALHOME/System/UT2004.log"

timestamp() { date '+%Y-%m-%d %H:%M:%S'; }
say() { printf '[%s] %s\n' "$(timestamp)" "$*"; }

# Locate PortMaster.
XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
if [ -d "/opt/system/Tools/PortMaster" ]; then
    controlfolder="/opt/system/Tools/PortMaster"
elif [ -d "/opt/tools/PortMaster" ]; then
    controlfolder="/opt/tools/PortMaster"
elif [ -d "$XDG_DATA_HOME/PortMaster" ]; then
    controlfolder="$XDG_DATA_HOME/PortMaster"
else
    controlfolder="/roms/ports/PortMaster"
fi

if [ ! -f "$controlfolder/control.txt" ]; then
    mkdir -p "$GAMEDIR"
    echo "[ERRO] PortMaster control.txt não encontrado: $controlfolder/control.txt"
    exit 1
fi

source "$controlfolder/control.txt"
[ -f "$controlfolder/mod_${CFW_NAME}.txt" ] && source "$controlfolder/mod_${CFW_NAME}.txt"
type get_controls >/dev/null 2>&1 && get_controls

mkdir -p "$CONFDIR"
cd "$GAMEDIR" || exit 1
[ -f "$LOGFILE" ] && cp -f "$LOGFILE" "$PREVLOG"
[ -f "$RUNTIMELOG" ] && cp -f "$RUNTIMELOG" "$PREVRUNTIME"
: > "$LOGFILE"
: > "$RUNTIMELOG"
exec > >(tee -a "$LOGFILE") 2>&1

finish() {
    local code="${1:-0}"
    say "Finalizando PortMaster."
    type pm_finish >/dev/null 2>&1 && pm_finish
    exit "$code"
}

say "============================================================"
say "UNREAL TOURNAMENT 2004 MODERNIZED - R36H"
say "Início: $(date)"
say "Game directory: $GAMEDIR"
say "System directory: $SYSTEMDIR"
say "Firmware: ${CFW_NAME:-unknown}"
say "Arquitetura: ${DEVICE_ARCH:-unknown}"
say "HOME: ${HOME:-unknown}"
say "============================================================"

say "[1] Sistema"
uname -a
if [ "$(uname -m 2>/dev/null)" != "aarch64" ] && [ "${DEVICE_ARCH:-}" != "aarch64" ]; then
    say "[AVISO] Dispositivo não identificado como AArch64."
fi

say "[2] Arquivos principais"
for f in "$GAMEBIN" "$SYSTEMDIR/Core.so" "$SYSTEMDIR/Engine.so" \
         "$SYSTEMDIR/SDLDrv.so" "$SYSTEMDIR/OpenGLDrv.so" "$LIBDIR/libSDL3.so.0"; do
    if [ -e "$f" ]; then ls -lh "$f"; else say "[FALTA] $f"; fi
done

if [ ! -f "$GAMEBIN" ]; then
    say "[ERRO] Executável não encontrado: $GAMEBIN"
    say "Esperado: ports/UT2004/System/ut2004-bin"
    type pm_message >/dev/null 2>&1 && pm_message "UT2004: executável ausente em ports/UT2004/System."
    finish 1
fi
[ -x "$GAMEBIN" ] || chmod +x "$GAMEBIN" 2>/dev/null
[ -x "$GAMEBIN" ] || { say "[ERRO] Executável sem permissão."; finish 1; }

say "[3] SDL3, bibliotecas e controles"
export XDG_DATA_HOME="$CONFDIR"
export SDL_GAMECONTROLLERCONFIG="${sdl_controllerconfig:-}"
# SDL3 was built with KMSDRM + GLES; no X11/Wayland on the R36H.
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-kmsdrm}"

# O firmware dArkOSen disponibiliza o driver EGL/GLES do Mali neste diretório.
# Prioriza-o sobre /lib/aarch64-linux-gnu, onde o loader encontrou EGL do Mesa.
MALI_LIBDIR="/usr/lib/aarch64-linux-gnu"
if [ -d "$MALI_LIBDIR" ]; then
    export LD_LIBRARY_PATH="$MALI_LIBDIR:$LIBDIR:$SYSTEMDIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
else
    export LD_LIBRARY_PATH="$LIBDIR:$SYSTEMDIR${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

# SDL3 KMSDRM recebe NULL ao carregar EGL; SDL_VIDEO_EGL_DRIVER força o caminho
# do driver correto nesse caso. SDL_EGL_LIBRARY é definido também como hint
# compatível do SDL, sem alterar o backend KMSDRM.
if [ -f "$MALI_LIBDIR/libEGL.so" ]; then
    export SDL_VIDEO_EGL_DRIVER="$MALI_LIBDIR/libEGL.so"
    export SDL_EGL_LIBRARY="$MALI_LIBDIR/libEGL.so"
fi

export SDL_MOUSE_RELATIVE_MODE_WARP=1
export SDL_MOUSE_RELATIVE_MODE_CENTER=1
# Ativa mensagens de diagnóstico de vídeo do SDL.
export SDL_LOGGING="${SDL_LOGGING:-video=debug}"

say "SDL_VIDEODRIVER=$SDL_VIDEODRIVER"
say "SDL_GAMECONTROLLERCONFIG: $([ -n "$SDL_GAMECONTROLLERCONFIG" ] && echo carregado || echo não-disponível)"
say "SDL mapping length: ${#SDL_GAMECONTROLLERCONFIG}"
say "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"
say "XDG_DATA_HOME=$XDG_DATA_HOME"
say "SDL_LOGGING=$SDL_LOGGING"
say "SDL_VIDEO_EGL_DRIVER=${SDL_VIDEO_EGL_DRIVER:-<padrão do SDL>}"
say "SDL_EGL_LIBRARY=${SDL_EGL_LIBRARY:-<padrão do SDL>}"
say "SDL_OPENGL_LIBRARY=${SDL_OPENGL_LIBRARY:-<padrão do SDL>}"
if [ -d "$MALI_LIBDIR" ]; then
    for lib in "$MALI_LIBDIR/libEGL.so" "$MALI_LIBDIR/libGLESv2.so" \
               "$MALI_LIBDIR/libgbm.so.1" "$MALI_LIBDIR/libdrm.so.2"; do
        if [ -e "$lib" ]; then
            say "Driver firmware: $lib"
            ls -l "$lib" 2>&1
            say "Destino real: $(readlink -f "$lib" 2>/dev/null)"
        else
            say "[AUSENTE] Driver firmware: $lib"
        fi
    done
else
    say "[AVISO] Diretório de bibliotecas do firmware não existe: $MALI_LIBDIR"
fi

say "[4] Dependências dinâmicas do executável"
command -v ldd >/dev/null 2>&1 && ldd "$GAMEBIN" 2>&1 || say "ldd indisponível."

say "[4.1] Bibliotecas gráficas do firmware (EGL/GLES/GBM/DRM)"
say "O SDL 3.2.10 KMSDRM procura por padrão libGLESv2.so.2 e libEGL.so.1."
for base in /lib /usr/lib /usr/local/lib /opt; do
    [ -d "$base" ] || continue
    find "$base" \( -name 'libEGL.so*' -o -name 'libGLESv2.so*' -o -name 'libgbm.so*' -o -name 'libdrm.so*' \) -print 2>/dev/null
done | sort -u | while IFS= read -r lib; do
    [ -n "$lib" ] || continue
    say "Biblioteca encontrada: $lib"
    ls -l "$lib" 2>&1
    command -v readlink >/dev/null 2>&1 && say "Destino real: $(readlink -f "$lib" 2>/dev/null)"
    if command -v ldd >/dev/null 2>&1; then
        ldd -r "$lib" 2>&1 | grep -Ei 'not found|undefined symbol|not a dynamic executable' | sed 's/^/    /'
    fi
done
if command -v ldconfig >/dev/null 2>&1; then
    say "Cache ldconfig (se disponível):"
    ldconfig -p 2>/dev/null | grep -Ei 'lib(EGL|GLESv2|gbm|drm)' || true
fi

say "[5] Inicializando controles"
# The controller is handled directly by SDL3 using PortMaster's mapping.
# GPTOKEYB2 only supplies the Start+Select exit shortcut; it does not remap
# the buttons to keyboard keys and therefore does not interfere with SDL input.
if [ -n "${GPTOKEYB2:-}" ]; then
    "$GPTOKEYB2" "$(basename "$GAMEBIN")" >/dev/null 2>&1 &
    say "GPTOKEYB2 iniciado (PID $!)."
else
    say "GPTOKEYB2 ausente; entrada nativa SDL3 continuará ativa."
fi

if type pm_platform_helper >/dev/null 2>&1; then
    pm_platform_helper "$GAMEBIN" >/dev/null 2>&1
    say "pm_platform_helper executado."
fi

cd "$SYSTEMDIR" || { say "[ERRO] Não foi possível acessar $SYSTEMDIR"; finish 1; }

say "[6] Iniciando jogo"
say "Executável: $GAMEBIN"
say "Diretório de trabalho: $SYSTEMDIR"
{
    echo "============================================================"
    echo "UT2004 runtime output"
    echo "Started: $(date)"
    echo "Executable: $GAMEBIN"
    echo "Working directory: $SYSTEMDIR"
    echo "SDL_VIDEODRIVER: $SDL_VIDEODRIVER"
    echo "============================================================"
} > "$RUNTIMELOG"

# No arguments are required. Optional manual arguments are passed through.
# LD_DEBUG foi removido nesta versão para reduzir ruído e custo de diagnóstico.
# Captura a memória antes da partida.
{
    echo "===== ANTES DO JOGO: $(date) ====="
    echo "--- /proc/meminfo ---"
    cat /proc/meminfo 2>&1
    echo "--- /proc/swaps ---"
    cat /proc/swaps 2>&1
    echo "--- ulimit ---"
    ulimit -a 2>&1
} > "$MEMORYLOG"

# Executa o jogo em background e amostra memória do sistema/processo a cada 2s.
"$GAMEBIN" "$@" >> "$RUNTIMELOG" 2>&1 &
GAME_PID=$!
say "UT2004 PID: $GAME_PID"

(
    while kill -0 "$GAME_PID" 2>/dev/null; do
        {
            echo "===== $(date '+%Y-%m-%d %H:%M:%S') ====="
            awk '/^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree):/ {print}' /proc/meminfo 2>/dev/null
            if [ -r "/proc/$GAME_PID/status" ]; then
                grep -E '^(VmPeak|VmSize|VmHWM|VmRSS|VmData|VmSwap):' "/proc/$GAME_PID/status" 2>/dev/null
            else
                echo "Status do processo indisponível."
            fi
        } >> "$MEMORYLOG"
        sleep 2
    done
) &
MEMORY_MONITOR_PID=$!

wait "$GAME_PID"
GAME_EXIT_CODE=$?
kill "$MEMORY_MONITOR_PID" 2>/dev/null
wait "$MEMORY_MONITOR_PID" 2>/dev/null

{
    echo
    echo "===== DEPOIS DO JOGO: $(date) ====="
    echo "UT2004 exit code: $GAME_EXIT_CODE"
    echo "--- /proc/meminfo ---"
    cat /proc/meminfo 2>&1
    echo "--- /proc/swaps ---"
    cat /proc/swaps 2>&1
} >> "$MEMORYLOG"

# O firmware pode bloquear dmesg; a falha também fica registrada.
{
    echo "===== KERNEL / OOM: $(date) ====="
    if command -v dmesg >/dev/null 2>&1; then
        dmesg 2>&1 | grep -iE 'out of memory|oom-kill|oom_reaper|killed process|memory cgroup out of memory|page allocation failure' || true
    else
        echo "dmesg não está disponível."
    fi
} > "$KERNELLOG"

{
    echo
    echo "UT2004 exit code: $GAME_EXIT_CODE"
    echo "Finished: $(date)"
} >> "$RUNTIMELOG"

say "[7] Saída do jogo (código $GAME_EXIT_CODE)"
cat "$RUNTIMELOG"
say "Diagnóstico de memória: $MEMORYLOG"
say "Diagnóstico OOM do kernel: $KERNELLOG"
say "LD_DEBUG desativado nesta execução."

say "[8] Log interno do Unreal"
FOUND_UNREAL_LOG=0
for candidate in "$UNREALLOG" \
    "$XDG_DATA_HOME/UT2004/System/UT2004.log" \
    "$XDG_DATA_HOME/ut2004/System/UT2004.log" \
    "$SYSTEMDIR/UT2004.log" "$GAMEDIR/UT2004.log"; do
    if [ -f "$candidate" ]; then
        FOUND_UNREAL_LOG=1
        say "Log encontrado: $candidate"
        cp -f "$candidate" "$GAMEDIR/UT2004-UnrealLog.txt" 2>/dev/null
        {
            echo
            echo "----- BEGIN $candidate -----"
            cat "$candidate"
            echo "----- END $candidate -----"
        } >> "$LOGFILE"
        break
    fi
done
[ "$FOUND_UNREAL_LOG" -eq 1 ] || say "Log interno não encontrado nos caminhos conhecidos."

say "[9] Resumo"
say "Launcher log: $LOGFILE"
say "Runtime log: $RUNTIMELOG"
say "Log anterior: $PREVLOG"
say "Runtime anterior: $PREVRUNTIME"
say "Diagnóstico de memória: $MEMORYLOG"
say "Diagnóstico OOM do kernel: $KERNELLOG"
say "Cópia do log Unreal: $GAMEDIR/UT2004-UnrealLog.txt"
say "Jogo encerrado."
finish "$GAME_EXIT_CODE"
