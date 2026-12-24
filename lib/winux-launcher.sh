#!/bin/bash
# winux/lib/winux-launcher.sh — the `winux` command
#
# Installed as $WX_BIN_DIR/winux -> this file.
#
#   winux                  interactive menu
#   winux run <exe> [...]  run a Windows executable
#   winux config list|get <k>|set <k> <v>
#   winux doctor           environment + driver report
#   winux status           short status line
#   winux update           re-sync packages
#   winux --version        print version
#
set -uo pipefail

WX_VERSION="1.0.0"

# ---- locate the winux libraries --------------------------------------------
# 1) next to this script (installed layout: $WX_ROOT/lib/winux/*.sh)
# 2) a repo checkout (dev layout: <repo>/lib/*.sh)
wx_bootstrap() {
    local here dir
    here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
    dir=''
    if [ -n "$here" ] && [ -f "$here/platform.sh" ]; then
        dir="$here"
    elif [ -n "$here" ] && [ -f "$here/../lib/platform.sh" ]; then
        dir="$here/../lib"
    elif [ -f "./lib/platform.sh" ]; then
        dir="./lib"
    fi
    if [ -z "$dir" ]; then
        echo "[winux error] cannot locate lib/platform.sh" >&2
        echo "[winux] expected at: $here/platform.sh or ./lib/platform.sh" >&2
        exit 1
    fi
    WX_LIB_DIR_ABS="$(cd "$dir" && pwd)"
    # shellcheck disable=SC2034  # read by lib/config.sh and lib/platform.sh
    WX_LIB_LOCAL="$(cd "$dir/.." && pwd)"

    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/platform.sh"
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/deps.sh"     2>/dev/null || true
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/engine.sh"   2>/dev/null || true
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/drivers.sh"  2>/dev/null || true
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/config.sh"   2>/dev/null || true
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/package-manager.sh" 2>/dev/null || true
    # shellcheck disable=SC1090
    . "$WX_LIB_DIR_ABS/menu.sh"     2>/dev/null || true

    wx_platform_init
    wx_config_init 2>/dev/null || true
    wx_resolve_engine 2>/dev/null || true
}

# ---- subcommands -----------------------------------------------------------
wx_cmd_doctor() {
    echo "${C_BOLD:-}Winux doctor${C_RESET:-}"
    wx_print_paths
    echo
    wx_probe_gpu
    wx_probe_accelerators
    wx_select_drivers
    wx_engine_status
    echo
    echo "Driver plan:"
    wx_print_driver_plan
    echo
    echo "Graphics probe:"
    if [ "$WX_VULKAN" = 1 ]; then echo "  Vulkan  : yes"; else echo "  Vulkan  : no"; fi
    if [ "$WX_OPENGL" = 1 ]; then echo "  OpenGL  : yes"; else echo "  OpenGL  : no"; fi
    echo "  GPU     : $WX_GPU_VENDOR ($WX_GPU_NAME)"
    echo
    echo "Config: $WX_CONFIG_FILE"
    [ -r "$WX_CONFIG_FILE" ] && echo "  readable: yes" || echo "  readable: no (will be created)"
}

wx_cmd_status() {
    wx_probe_gpu 2>/dev/null || true
    wx_probe_accelerators 2>/dev/null || true
    wx_select_drivers 2>/dev/null || true
    printf '%s/%s  engine=%s  gpu=%s→%s  vulkan=%s  root=%s\n' \
        "$WX_OS" "$WX_ARCH" "$WX_ENGINE" "$WX_GPU_VENDOR" \
        "${WX_DRIVER_GPU:-?}" "$WX_VULKAN" "$WX_ROOT"
}

wx_cmd_run() {
    [ $# -ge 1 ] || { wx_err "usage: winux run <exe> [args...]"; exit 2; }
    local exe="$1"; shift
    [ -f "$exe" ] || { wx_err "not found: $exe"; exit 1; }
    wx_engine_env
    case "$WX_ENGINE" in
        native) exec wine "$exe" "$@" ;;
        box64)  exec box64 "$WX_PREFIX/bin/wine" "$exe" "$@" ;;
        box86)  exec box86 "$WX_PREFIX/bin/wine" "$exe" "$@" ;;
    esac
    wx_die "unknown engine '$WX_ENGINE'"
}

wx_cmd_config() {
    local sub="${1:-list}"; shift || true
    case "$sub" in
        list) wx_config_list ;;
        get)  [ $# -ge 1 ] || { wx_err "usage: winux config get <key>"; exit 2; }
              wx_get "$1" ;;
        set)  [ $# -ge 2 ] || { wx_err "usage: winux config set <key> <value>"; exit 2; }
              wx_set "$1" "$2" && echo "ok" ;;
        *)    wx_err "unknown config subcommand: $sub"; exit 2 ;;
    esac
}

wx_cmd_update() {
    command -v pm_sync_all >/dev/null 2>&1 || wx_die "package-manager not available"
    pm_sync_all
}

wx_usage() {
    cat <<EOF
winux $WX_VERSION — run Windows apps on Linux

Usage:
  winux                     interactive menu
  winux run <exe> [args]    run a Windows executable
  winux doctor              full environment + driver report
  winux status              one-line status
  winux update              re-sync winux packages
  winux config list         show all settings
  winux config get <key>    print one setting
  winux config set <k> <v>  change one setting (validated)
  winux --version           print version
  winux --help              this help

Environment overrides:
  WX_ENGINE_OVERRIDE        force native|box64|box86
  WX_FORCE_USER_PATH=1      install to ~/.local/share/winux even as root
  WX_PAYLOAD_SOURCE         gitlab|local|none
  NO_COLOR=1                disable ANSI colors
EOF
}

# ---- main ------------------------------------------------------------------
main() {
    wx_bootstrap

    local cmd="${1:-}"
    [ $# -gt 0 ] && shift || true

    case "$cmd" in
        ''|menu)      wx_menu_main ;;
        run)          wx_cmd_run "$@" ;;
        doctor)       wx_cmd_doctor ;;
        status)       wx_cmd_status ;;
        update)       wx_cmd_update ;;
        config)       wx_cmd_config "$@" ;;
        -v|--version) echo "winux $WX_VERSION" ;;
        -h|--help)    wx_usage ;;
        help)         wx_usage ;;
        *)
            wx_err "unknown command: $cmd"
            wx_usage
            exit 2
            ;;
    esac
}

main "$@"
