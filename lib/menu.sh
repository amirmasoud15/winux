#!/bin/bash
# winux/lib/menu.sh — interactive TUI for Winux
#
# The upstream mobox menu ships inside a binary tarball on GitLab; this is a
# clean-room replacement built on the winux libraries. It needs nothing beyond
# bash + ANSI escapes (dialog/whiptail are used when present).
#
# Requires: lib/platform.sh, lib/config.sh, lib/engine.sh, lib/drivers.sh

# shellcheck shell=bash

WX_MENU_RUNNING=0

# --------------------------------------------------------------- colors ----
if [ -t 1 ] && [ "${NO_COLOR:-0}" != "1" ]; then
    C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'
    C_RED=$'\033[31m';  C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
    C_CYAN=$'\033[36m'
else
    C_RESET=''; C_BOLD=''; C_DIM=''
    C_RED=''; C_GREEN=''; C_YELLOW=''; C_CYAN=''
fi

wx_banner() {
    cat <<EOF
${C_CYAN}${C_BOLD}
  __        __  _   _ _____ _   _ _____
  \\ \\      / / | \\ | | ____| \\ | | ____|
   \\ \\ /\\ / /  |  \\| |  _| |  \\| |  _|
    \\ V  V /   | |\\  | |___| |\\  | |___
     \\_/\\_/    |_| \\_|_____|_| \\_|_____|
${C_RESET}${C_DIM}  run Windows apps on Linux · ${C_BOLD}v${INSTALL_VERSION:-1.0.0}${C_RESET}
EOF
}

wx_rule() { printf '%s\n' "${C_DIM}──────────────────────────────────────────────${C_RESET}"; }

# ------------------------------------------------------------- status -------
wx_menu_status() {
    wx_rule
    printf '  %-14s %s\n' "Platform"  "$WX_OS ($WX_OS_ID) · $WX_ARCH"
    printf '  %-14s %s\n' "Engine"    "$WX_ENGINE (${WX_ENGINE_BIN:-not installed yet})"
    printf '  %-14s %s\n' "GPU"       "$WX_GPU_VENDOR → $WX_DRIVER_GPU"
    printf '  %-14s %s\n' "DirectX"   "$WX_DRIVER_DX"
    printf '  %-14s %s\n' "Wine"      "$WX_DRIVER_WINE"
    printf '  %-14s %s\n' "Root"      "$WX_ROOT"
    printf '  %-14s %s\n' "Config"    "$WX_CONFIG_FILE"
    wx_rule
}

# ------------------------------------------------------------- helpers ------
wx_prompt() {
    # wx_prompt <prompt> -> echoes answer
    local __p="$1" __a
    printf '%s' "$__p"
    read -r __a || return 1
    printf '%s' "$__a"
}

wx_confirm() {
    local a
    printf '%s [y/N] ' "$1"
    read -r a || return 1
    case "$a" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# --------------------------------------------------------------- menus ------
wx_menu_run_game() {
    echo
    echo "${C_BOLD}Run a Windows application${C_RESET}"
    local paths="${game_paths:-$(wx_get game_paths "$HOME/Games")}"
    local IFS=':'
    local d found=0
    echo "${C_DIM}Searching: $paths${C_RESET}"
    for d in $paths; do
        d="${d/#\~/$HOME}"
        [ -d "$d" ] || continue
        while IFS= read -r f; do
            printf '  %s\n' "$f"; found=1
        done < <(find "$d" -maxdepth 3 \( -iname '*.exe' -o -iname '*.bat' \) 2>/dev/null | head -40)
    done
    [ "$found" = '1' ] || echo "  ${C_DIM}(no .exe found — add paths in $WX_CONFIG_FILE)${C_RESET}"

    echo
    local exe
    printf 'Path to .exe (or Enter to cancel): '
    read -r exe || return 0
    [ -n "$exe" ] || return 0
    [ -f "$exe" ] || { echo "${C_RED}not found: $exe${C_RESET}"; return 0; }

    wx_engine_env
    local cmd=()
    case "$WX_ENGINE" in
        native) cmd=(wine "$exe") ;;
        box64)  cmd=(box64 "$WX_PREFIX/bin/wine" "$exe") ;;
        box86)  cmd=(box86 "$WX_PREFIX/bin/wine" "$exe") ;;
    esac
    echo "${C_DIM}running: ${cmd[*]}${C_RESET}"
    "${cmd[@]}"
}

wx_menu_settings() {
    while true; do
        echo
        echo "${C_BOLD}Settings${C_RESET}"
        echo "  1) View all settings"
        echo "  2) Set a value"
        echo "  3) Reset to defaults"
        echo "  0) Back"
        printf '> '
        local c; read -r c || return 0
        case "$c" in
            1) wx_config_list ;;
            2)
                printf 'key:   '; local k; read -r k || continue
                printf 'value: '; local v; read -r v || continue
                wx_set "$k" "$v" && echo "${C_GREEN}saved${C_RESET}"
                ;;
            3)
                if wx_confirm "Reset ALL settings to defaults?"; then
                    rm -f "$WX_CONFIG_FILE"
                    # shellcheck disable=SC2034
                    WX_SETTINGS=()
                    # shellcheck disable=SC2034
                    WX_CONFIG_LOADED=0
                    wx_config_init
                    echo "${C_GREEN}defaults restored${C_RESET}"
                fi
                ;;
            0) return 0 ;;
        esac
    done
}

wx_menu_drivers() {
    echo
    echo "${C_BOLD}Driver plan${C_RESET}"
    wx_probe_gpu
    wx_probe_accelerators
    wx_print_driver_plan
    echo
    if wx_confirm "Install/refresh these drivers now?"; then
        wx_install_drivers
    fi
}

wx_menu_system() {
    echo
    echo "${C_BOLD}System${C_RESET}"
    wx_print_paths
    echo
    echo "  1) Validate package integrity"
    echo "  2) List installed packages"
    echo "  3) Show engine status"
    echo "  4) Open config file"
    echo "  0) Back"
    printf '> '
    local c; read -r c || return 0
    case "$c" in
        1) pm_validate_all ;;
        2) pm_list_installed ;;
        3) wx_engine_status ;;
        4) ${EDITOR:-vi} "$WX_CONFIG_FILE" 2>/dev/null || echo "$WX_CONFIG_FILE" ;;
        0) return 0 ;;
    esac
}

wx_menu_about() {
    echo
    echo "${C_BOLD}Winux${C_RESET} — run Windows apps on Linux"
    echo
    echo "  Fork of mobox (olegos2/mobox), reworked for:"
    echo "    · Debian / Ubuntu / Fedora / Arch / openSUSE + Termux"
    echo "    · amd64 · arm64 · i386 · armhf · armel"
    echo "    · secure package handling, validated settings"
    echo
    echo "  Repo: https://github.com/amirmasoud15/winux"
    echo "  Engine: $WX_ENGINE   Platform: $WX_OS/$WX_ARCH"
}

# ------------------------------------------------------------ main loop ------
wx_menu_main() {
    WX_MENU_RUNNING=1
    wx_probe_gpu
    wx_probe_accelerators
    wx_select_drivers

    while [ "$WX_MENU_RUNNING" = '1' ]; do
        clear 2>/dev/null || printf '\n'
        wx_banner
        wx_menu_status
        echo "  1) Run a Windows application"
        echo "  2) Drivers"
        echo "  3) Settings"
        echo "  4) System / diagnostics"
        echo "  5) About"
        echo "  0) Exit"
        echo
        printf '%s> %s' "$C_CYAN" "$C_RESET"
        local c
        read -r c || break
        case "$c" in
            1) wx_menu_run_game ;;
            2) wx_menu_drivers ;;
            3) wx_menu_settings ;;
            4) wx_menu_system ;;
            5) wx_menu_about ;;
            0|q|Q) WX_MENU_RUNNING=0 ;;
            *) printf '%sUnknown option%s\n' "$C_YELLOW" "$C_RESET"; sleep 1 ;;
        esac
    done
    echo "bye."
}
