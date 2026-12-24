#!/bin/bash
# winux/lib/engine.sh — execution engine selection
#
# The engine translates guest CPU instructions to the host CPU:
#
#   host arch   guest (Windows x86)   engine
#   ---------   -------------------   ---------------------------------
#   amd64       x86_64 / x86          native   (CPU already matches)
#   i386        x86                   native   (CPU already matches)
#   arm64       x86_64                box64    (dynarec translation)
#   arm64       x86                   box64    (WoW64 / box86 fallback)
#   armhf       x86                   box86    (32-bit dynarec)
#   armel       x86                   box86
#
# On x86 hosts there is nothing to translate, so winux skips box64/box86
# entirely and runs Wine natively — faster and far more stable.
#
# Requires lib/platform.sh.

# shellcheck shell=bash

WX_ENGINE=''            # native | box64 | box86
WX_ENGINE_BIN=''        # resolved path to the engine binary
WX_GUEST_BITS=64        # 32 | 64  (Windows app bitness we will run)

# ------------------------------------------------------------ selection -----
wx_resolve_engine() {
    # explicit override wins
    if [ -n "${WX_ENGINE_OVERRIDE:-}" ]; then
        WX_ENGINE="$WX_ENGINE_OVERRIDE"
        wx_info "engine overridden by WX_ENGINE_OVERRIDE=$WX_ENGINE"
        return 0
    fi

    case "$WX_ARCH" in
        amd64|i386)
            # Host CPU already speaks x86 — no translation layer needed.
            WX_ENGINE='native'
            ;;
        arm64)
            WX_ENGINE='box64'
            ;;
        armhf|armel)
            WX_ENGINE='box86'
            ;;
        *)
            WX_ENGINE='box64'   # best guess for anything else ARM-like
            wx_warn "unknown arch '$WX_ARCH' — defaulting to box64"
            ;;
    esac
}

# Which Windows bitness can this engine actually run?
wx_engine_capabilities() {
    case "$WX_ENGINE" in
        native)
            if [ "$WX_ARCH" = 'amd64' ]; then
                WX_GUEST_BITS=64        # + WoW64 for 32-bit apps
            else
                WX_GUEST_BITS=32
            fi
            ;;
        box64)
            WX_GUEST_BITS=64            # + WoW64 for 32-bit apps
            ;;
        box86)
            WX_GUEST_BITS=32            # 32-bit only
            ;;
    esac
}

# Locate the engine binary inside the prefix.
wx_find_engine_bin() {
    WX_ENGINE_BIN=''
    local -a candidates=()

    case "$WX_ENGINE" in
        native) candidates=(
                    "$WX_PREFIX/bin/wine64"
                    "$WX_PREFIX/bin/wine"
                    "$(command -v wine64 2>/dev/null || true)"
                    "$(command -v wine 2>/dev/null || true)"
                ) ;;
        box64)  candidates=(
                    "$WX_PREFIX/bin/box64"
                    "$WX_PREFIX/opt/box64/bin/box64"
                    "$(command -v box64 2>/dev/null || true)"
                ) ;;
        box86)  candidates=(
                    "$WX_PREFIX/bin/box86"
                    "$WX_PREFIX/opt/box86/bin/box86"
                    "$(command -v box86 2>/dev/null || true)"
                ) ;;
    esac

    local c
    for c in "${candidates[@]}"; do
        [ -n "$c" ] && [ -x "$c" ] && { WX_ENGINE_BIN="$c"; return 0; }
    done
    return 1
}

# Environment the engine needs (paths, dynarec tuning, esync).
wx_engine_env() {
    # scratch dir for wine esync (Android has no /dev/shm)
    export WINEPREFIX="${WINEPREFIX:-$WX_PREFIX/prefixes/default}"
    export WINEESYNC=1

    if [ "$WX_OS" = 'termux' ]; then
        # Termux-specific: esync must use files instead of POSIX shm
        export WINEESYNC_TERMUX=1
        export TMPDIR="$WX_TMP_DIR"
        export WINEPREFIX="$WX_PREFIX/prefixes/default"
        case "$WX_ENGINE" in
            box64) export BOX64_LD_LIBPATH="$WX_PREFIX/lib/x86_64-linux-gnu" ;;
            box86) export BOX86_LD_LIBPATH="$WX_PREFIX/lib/i386-linux-gnu" ;;
        esac
    else
        export TMPDIR="${TMPDIR:-$WX_TMP_DIR}"
        # native desktop: let the distro's own loader do its job
        [ "$WX_ENGINE" = 'native' ] && unset BOX64_LD_LIBPATH BOX86_LD_LIBPATH 2>/dev/null || true
    fi

    # dynarec tuning (safe defaults; user can override in winux.conf)
    export BOX64_DYNAREC="${BOX64_DYNAREC:-1}"
    export BOX64_DYNAREC_TEST="${BOX64_DYNAREC_TEST:-0}"
    export BOX86_DYNAREC="${BOX86_DYNAREC:-1}"
}

wx_engine_status() {
    wx_resolve_engine
    wx_engine_capabilities
    wx_find_engine_bin
    echo "Engine        : $WX_ENGINE"
    echo "  binary      : ${WX_ENGINE_BIN:-<not installed yet>}"
    echo "  guest bits  : $WX_GUEST_BITS"
    echo "  host arch   : $WX_ARCH"
}

# Print a human-readable compatibility line for a given guest bitness.
wx_engine_can_run() {
    # wx_engine_can_run <32|64>
    wx_resolve_engine
    wx_engine_capabilities
    local want="$1"
    case "$WX_ENGINE" in
        native|box64) return 0 ;;              # both 32 and 64 (WoW64)
        box86)        [ "$want" = '32' ] && return 0 || return 1 ;;
    esac
    return 1
}
