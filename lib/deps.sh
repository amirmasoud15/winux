#!/bin/bash
# winux/lib/deps.sh — distribution detection and host dependency installation
#
# Targets, in priority order:
#   1. Termux            (Android)
#   2. Debian / Ubuntu   (+ derivatives: Mint, Pop!_OS, Kali, Raspbian,
#                          Elementary, Zorin, Neon — all report ID_LIKE=debian)
#   3. Fedora / RHEL     (dnf)
#   4. Arch / Manjaro    (pacman)
#   5. openSUSE          (zypper)
#
# Every arch winux supports (amd64 arm64 i386 armhf armel) uses the same
# dependency list; only the package *names* differ per distro.
#
# Requires lib/platform.sh.

# shellcheck shell=bash

WX_DEPS_MISSING=()
WX_DEPS_FAILED=()

# ------------------------------------------------------- dep definitions ----
# One canonical list; distros map these to their own package names.
WX_DEPS_CORE=(curl wget ca-certificates tar xz-utils patchelf binutils)
WX_DEPS_ARCHIVE=(p7zip-full unzip)
WX_DEPS_GRAPHICS=(libgl1 libglx-mesa0 libgl1-mesa-dri libegl-mesa0 libgbm1
                  mesa-utils mesa-vulkan-drivers)
WX_DEPS_X11=(libx11-6 libxrandr2 libxext6 libxinerama1 libxi6 libxfixes3
             libxcursor1 libxcomposite1 libxdamage1 libxkbcommon0)
WX_DEPS_AUDIO=(libpulse0)
WX_DEPS_MISC=(libdrm2 libwayland-server0 libncurses6 procps)

# package name overrides when a distro names things differently
declare -gA WX_PKG_ALIAS_DNF=(
    [p7zip-full]='p7zip'
    [libgl1]='mesa-libGL'
    [libgl1-mesa-dri]='mesa-dri-drivers'
    [libglx-mesa0]='mesa-libGLX'
    [libegl-mesa0]='mesa-libEGL'
    [mesa-vulkan-drivers]='mesa-vulkan-drivers'
    [libgbm1]='mesa-dri-drivers'
    [libx11-6]='libX11'
    [libxrandr2]='libXrandr'
    [libxext6]='libXext'
    [libxinerama1]='libXinerama'
    [libxi6]='libXi'
    [libxfixes3]='libXfixes'
    [libxcursor1]='libXcursor'
    [libxcomposite1]='libXcomposite'
    [libxdamage1]='libXdamage'
    [libxkbcommon0]='libxkbcommon'
    [libpulse0]='pulseaudio-libs'
    [libdrm2]='libdrm'
    [libwayland-server0]='wayland'
    [libncurses6]='ncurses-libs'
    [patchelf]='patchelf'
    [binutils]='binutils'
    [p7zip-full]='p7zip'
    [unzip]='unzip'
    [ca-certificates]='ca-certificates'
    [tar]='tar'
    [xz-utils]='xz'
    [mesa-utils]='mesa-demos'
    [procps]='procps-ng'
    [wget]='wget'
    [curl]='curl'
)
declare -gA WX_PKG_ALIAS_PACMAN=(
    [p7zip-full]='p7zip'
    [libgl1]='mesa'
    [libgl1-mesa-dri]='mesa'
    [libglx-mesa0]='mesa'
    [libegl-mesa0]='mesa'
    [mesa-vulkan-drivers]='vulkan-driver'
    [libgbm1]='mesa'
    [libx11-6]='libx11'
    [libxrandr2]='libxrandr'
    [libxext6]='libxext'
    [libxinerama1]='libxinerama'
    [libxi6]='libxi'
    [libxfixes3]='libxfixes'
    [libxcursor1]='libxcursor'
    [libxcomposite1]='libxcomposite'
    [libxdamage1]='libxdamage'
    [libxkbcommon0]='libxkbcommon'
    [libpulse0]='libpulse'
    [libdrm2]='libdrm'
    [libwayland-server0]='wayland'
    [libncurses6]='ncurses'
    [patchelf]='patchelf'
    [binutils]='binutils'
    [p7zip-full]='p7zip'
    [unzip]='unzip'
    [ca-certificates]='ca-certificates'
    [tar]='tar'
    [xz-utils]='xz'
    [mesa-utils]='mesa-utils'
    [procps]='procps-ng'
    [wget]='wget'
    [curl]='curl'
)

wx_deps_all() {
    printf '%s\n' "${WX_DEPS_CORE[@]}" "${WX_DEPS_ARCHIVE[@]}" \
                  "${WX_DEPS_GRAPHICS[@]}" "${WX_DEPS_X11[@]}" \
                  "${WX_DEPS_AUDIO[@]}" "${WX_DEPS_MISC[@]}"
}

# ------------------------------------------------------------ installers ----
wx_sudo() {
    if [ "$WX_IS_ROOT" = '1' ]; then return 0; fi
    if command -v sudo >/dev/null 2>&1; then sudo "$@"; return $?; fi
    return 127
}

# apt: report which packages failed instead of hiding output (upstream bug)
wx_deps_apt() {
    wx_info "Refreshing apt indexes"
    if ! wx_sudo apt-get update >/dev/null; then
        wx_warn "apt-get update reported errors — continuing with cached indexes"
    fi

    local -a pkg_list=()
    mapfile -t pkg_list < <(wx_deps_all)
    local p failed=()
    # Install in one shot first (fast path); fall back to per-package to
    # identify exactly what is unavailable on this distro/release.
    if wx_sudo apt-get install -y --no-install-recommends "${pkg_list[@]}" >/dev/null 2>&1; then
        wx_ok "all ${#pkg_list[@]} host packages installed"
        return 0
    fi
    wx_warn "bulk install failed — retrying package by package"
    for p in "${pkg_list[@]}"; do
        if wx_sudo apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1; then
            continue
        fi
        if wx_sudo apt-get install -y --no-install-recommends "$p" 2>&1 | tail -3 | grep -qi 'unable to locate'; then
            WX_DEPS_MISSING+=("$p")
        else
            failed+=("$p")
        fi
    done
    [ "${#failed[@]}" -gt 0 ] && wx_warn "could not install: ${failed[*]}"
    return 0
}

wx_deps_dnf() {
    local -a pkg_list=()
    local p mapped
    while IFS= read -r p; do
        mapped="${WX_PKG_ALIAS_DNF[$p]:-$p}"
        pkg_list+=("$mapped")
    done < <(wx_deps_all)
    wx_sudo dnf install -y "${pkg_list[@]}" >/dev/null 2>&1 \
        || wx_warn "dnf reported errors — some packages may be missing"
}

wx_deps_pacman() {
    local -a pkg_list=()
    local p mapped
    while IFS= read -r p; do
        mapped="${WX_PKG_ALIAS_PACMAN[$p]:-$p}"
        pkg_list+=("$mapped")
    done < <(wx_deps_all)
    wx_sudo pacman -Sy --noconfirm --needed "${pkg_list[@]}" >/dev/null 2>&1 \
        || wx_warn "pacman reported errors — some packages may be missing"
}

wx_deps_zypper() {
    local -a pkg_list=()
    mapfile -t pkg_list < <(wx_deps_all)
    wx_sudo zypper --non-interactive install "${pkg_list[@]}" >/dev/null 2>&1 \
        || wx_warn "zypper reported errors — some packages may be missing"
}

wx_deps_termux() {
    local -a pkg_list=(
        x11-repo root-repo
        pulseaudio xwayland wget curl tsu patchelf p7zip
        ncurses-utils hashdeep binutils tar xz-utils unzip
        termux-x11-nightly
    )
    local p
    for p in "${pkg_list[@]}"; do
        if ! pkg install -y "$p" >/dev/null 2>&1; then
            case "$p" in
                # hard requirements
                curl|wget|tar|xz-utils|binutils) WX_DEPS_MISSING+=("$p") ;;
                # optional / repo-dependent
                *) wx_warn "optional package '$p' unavailable" ;;
            esac
        fi
    done
}

# --------------------------------------------------------------- entry ------
wx_install_deps() {
    WX_DEPS_MISSING=()
    WX_DEPS_FAILED=()

    case "$WX_PKG_MGR" in
        pkg)     wx_deps_termux ;;
        apt)     wx_deps_apt ;;
        dnf)     wx_deps_dnf ;;
        pacman)  wx_deps_pacman ;;
        zypper)  wx_deps_zypper ;;
        *)
            wx_warn "no supported package manager found (got '${WX_PKG_MGR:-none}')"
            wx_warn "install these manually: $(wx_deps_all | tr '\n' ' ')"
            return 0
            ;;
    esac

    if [ "${#WX_DEPS_MISSING[@]}" -gt 0 ]; then
        wx_die "required packages are not available on this system: ${WX_DEPS_MISSING[*]}"
    fi
    wx_ok "host dependencies ready"
}

# Verify the graphics stack is actually usable before we promise anything.
wx_verify_graphics() {
    local ok=1
    if [ "$WX_OS" = 'termux' ]; then
        [ -e "${PREFIX:-/usr}/lib/libGL.so" ] || ok=0
    else
        ldconfig -p 2>/dev/null | grep -q 'libGL\.so' || ok=0
    fi
    if [ "$ok" = '1' ]; then
        wx_ok "OpenGL stack present"
    else
        wx_warn "OpenGL libraries not found — 3D acceleration may be unavailable"
    fi
}
