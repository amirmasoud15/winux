#!/bin/bash
# winux/lib/platform.sh — platform, architecture and install-path detection
#
# Sourced by `install` and by the winux runtime. Sets:
#   WX_OS          termux | debian | ubuntu | linux
#   WX_OS_ID       os-release ID (debian, ubuntu, ...) or 'termux'
#   WX_OS_VERSION  version string ('' when unknown)
#   WX_ARCH        canonical arch: amd64 | arm64 | i386 | armhf | armel
#   WX_KERNEL_M    raw `uname -m`
#   WX_ROOT        install root (see wx_resolve_paths)
#   WX_PREFIX      prefix the payload expects ($PREFIX on termux, $WX_ROOT/usr elsewhere)
#   WX_IS_ROOT     1 when running as uid 0
#   WX_PKG_MGR     apt | pkg
#   WX_LIB_DIR     where winux's own scripts live
#   WX_OPT_DIR     opt/ state dir (package-manager, config, logs)
#   WX_BIN_DIR     bin/ dir linked into PATH
#   WX_CACHE_DIR   download cache
#   WX_TMP_DIR     scratch tmp used by wine esync / box64

# shellcheck shell=bash

# ---------------------------------------------------------------- logging ----
wx_ts()  { date '+%Y-%m-%d %H:%M:%S'; }
wx_info(){ printf '\033[1;34m[winux]\033[0m %s\n' "$*"; }
wx_ok()  { printf '\033[1;32m[winux]\033[0m %s\n' "$*"; }
wx_warn(){ printf '\033[1;33m[winux warn]\033[0m %s\n' "$*" >&2; }
wx_err() { printf '\033[1;31m[winux error]\033[0m %s\n' "$*" >&2; }
wx_die() { wx_err "$*"; exit 1; }

# ------------------------------------------------------------- detection ----
wx_detect_platform() {
    WX_OS='linux'
    WX_OS_ID='unknown'
    WX_OS_VERSION=''
    WX_PKG_MGR=''

    # --- Termux must be checked first: it reports a Linux-like environment.
    if [ -n "${PREFIX:-}" ] && [[ "${PREFIX}" == /data/data/com.termux/* ]]; then
        WX_OS='termux'
        WX_OS_ID='termux'
        WX_OS_VERSION=''
        WX_PKG_MGR='pkg'
        return 0
    fi
    # Some Termux builds only expose the env var / android marker.
    if [ -n "${TERMUX_VERSION:-}" ] || [ -f /data/data/com.termux/files/usr/etc/termux-version ]; then
        WX_OS='termux'
        WX_OS_ID='termux'
        WX_PKG_MGR='pkg'
        return 0
    fi

    # --- Debian family via os-release
    local osr=''
    for osr in /etc/os-release /usr/lib/os-release; do
        [ -r "$osr" ] || continue
        # shellcheck disable=SC1090
        . "$osr"
        WX_OS_ID="${ID:-unknown}"
        WX_OS_VERSION="${VERSION_ID:-${VERSION:-}}"
        case "${ID_LIKE:-} ${ID:-}" in
            *debian*) WX_OS='debian' ;;
            *ubuntu*) WX_OS='ubuntu' ;;
            *)        WX_OS='linux'  ;;
        esac
        case "$WX_OS_ID" in
            debian) WX_OS='debian' ;;
            ubuntu) WX_OS='ubuntu' ;;
        esac
        break
    done

    # --- package manager
    if command -v apt-get >/dev/null 2>&1; then
        WX_PKG_MGR='apt'
    elif command -v dnf >/dev/null 2>&1; then
        WX_PKG_MGR='dnf'
    elif command -v pacman >/dev/null 2>&1; then
        WX_PKG_MGR='pacman'
    elif command -v zypper >/dev/null 2>&1; then
        WX_PKG_MGR='zypper'
    fi
}

# Maps `uname -m` to the Debian multiarch triplet winux uses everywhere.
# Pass an optional machine string to override (used by tests).
wx_detect_arch() {
    WX_KERNEL_M="${1:-$(uname -m 2>/dev/null || echo unknown)}"
    case "$WX_KERNEL_M" in
        x86_64|amd64)          WX_ARCH='amd64' ;;
        aarch64|arm64)         WX_ARCH='arm64' ;;
        i686|i586|i486|i386|x86) WX_ARCH='i386' ;;
        armv7l|armv7*|armhf)   WX_ARCH='armhf' ;;
        armv6l|armel)          WX_ARCH='armel' ;;
        *)
            WX_ARCH='unknown'
            return 1
            ;;
    esac
    return 0
}

wx_is_root() {
    [ "$(id -u)" = "0" ] && WX_IS_ROOT=1 || WX_IS_ROOT=0
    return 0
}

# ---------------------------------------------------------- path resolve ----
# Termux      : everything under $PREFIX (its own path), payload expects
#               $PREFIX/glibc, so WX_PREFIX=$PREFIX/glibc.
# Real Linux  : /opt/winux when we are root (or /opt is writable),
#               otherwise ~/.local/share/winux — no sudo required.
wx_resolve_paths() {
    if [ "$WX_OS" = 'termux' ]; then
        : "${PREFIX:=/data/data/com.termux/files/usr}"
        WX_ROOT="$PREFIX"
        WX_PREFIX="$PREFIX/glibc"
    else
        local opt_dir='/opt/winux'
        if [ "${WX_FORCE_USER_PATH:-0}" = "1" ] || { [ "$WX_IS_ROOT" != "1" ] && [ ! -w /opt ]; }; then
            WX_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/winux"
        else
            WX_ROOT="$opt_dir"
        fi
        WX_PREFIX="$WX_ROOT/usr"
    fi

    WX_LIB_DIR="$WX_ROOT/lib/winux"
    WX_OPT_DIR="$WX_ROOT/opt/winux"
    WX_BIN_DIR="$WX_ROOT/bin"
    WX_CACHE_DIR="$WX_ROOT/cache"
    WX_TMP_DIR="$WX_ROOT/tmp"
    WX_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/winux"
    WX_CONFIG_FILE="$WX_CONFIG_DIR/winux.conf"
    WX_LOG_DIR="$WX_OPT_DIR/logs"

    export WX_ROOT WX_PREFIX WX_LIB_DIR WX_OPT_DIR WX_BIN_DIR \
           WX_CACHE_DIR WX_TMP_DIR WX_CONFIG_DIR WX_CONFIG_FILE WX_LOG_DIR
}

wx_print_paths() {
    wx_info "OS            : $WX_OS ($WX_OS_ID ${WX_OS_VERSION:-}) [pkg: ${WX_PKG_MGR:-none}]"
    wx_info "Architecture  : $WX_ARCH (kernel: $WX_KERNEL_M)"
    wx_info "Running as    : $([ "$WX_IS_ROOT" = 1 ] && echo root || echo "user ($(id -un))")"
    wx_info "Install root  : $WX_ROOT"
    wx_info "Prefix        : $WX_PREFIX"
    wx_info "Config        : $WX_CONFIG_FILE"
}

# Create every directory the installer needs.
wx_make_dirs() {
    mkdir -p "$WX_ROOT" "$WX_LIB_DIR" "$WX_OPT_DIR" "$WX_BIN_DIR" \
             "$WX_CACHE_DIR" "$WX_TMP_DIR" "$WX_CONFIG_DIR" "$WX_LOG_DIR" \
             "$WX_PREFIX" 2>/dev/null || wx_die "cannot create install dirs under $WX_ROOT"
    chmod 755 "$WX_ROOT" "$WX_LIB_DIR" "$WX_OPT_DIR" "$WX_BIN_DIR" 2>/dev/null || true
}

# Append winux's bin dir to PATH for the current shell and for login shells.
wx_link_path() {
    local line='export PATH="'"$WX_BIN_DIR"':$PATH"'
    case ":$PATH:" in
        *":$WX_BIN_DIR:"*) : ;;
        *) export PATH="$WX_BIN_DIR:$PATH" ;;
    esac
    local rc
    for rc in "$HOME/.bashrc" "$HOME/.profile" "$HOME/.zshrc"; do
        [ -e "$rc" ] || continue
        grep -Fqx "$line" "$rc" 2>/dev/null && continue
        printf '\n# winux\n%s\n' "$line" >> "$rc"
    done
}

# Create the `winux` command.
wx_link_launcher() {
    ln -sf "$WX_LIB_DIR/winux-launcher.sh" "$WX_BIN_DIR/winux"
    chmod +x "$WX_LIB_DIR/winux-launcher.sh" 2>/dev/null || true
}

# ------------------------------------------------------------------ init ----
# Convenience: run every detection step in order.
wx_platform_init() {
    wx_detect_platform
    wx_detect_arch || wx_warn "unrecognized architecture '$WX_KERNEL_M' — continuing with generic settings"
    wx_is_root
    wx_resolve_paths
}
