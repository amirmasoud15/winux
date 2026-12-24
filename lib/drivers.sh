#!/bin/bash
# winux/lib/drivers.sh — GPU/driver detection and selection
#
# Winux needs three kinds of "drivers":
#   1. Host GPU driver      (Turnip for Adreno, Mesa VirGL otherwise)
#   2. DirectX translation  (DXVK / VKD3D for Vulkan, wined3d for OpenGL)
#   3. Compatibility layer  (Wine)
#
# This layer only decides WHAT to install and WHERE it comes from.
# The binaries themselves are fetched from the configured source at install
# time (GitLab payload on Termux, distro packages / upstream releases on
# Debian & Ubuntu).
#
# Requires lib/platform.sh.

# shellcheck shell=bash

WX_GPU_VENDOR=''      # qualcomm | arm | intel | amd | nvidia | vm | unknown
WX_GPU_NAME=''         # raw detection string
WX_VULKAN=0            # 1 when a Vulkan loader is present
WX_OPENGL=0            # 1 when GL libs are present
WX_DRIVER_GPU=''       # selected: turnip | virgl | native
WX_DRIVER_DX=''        # selected: dxvk | vkd3d | wined3d
WX_DRIVER_WINE=''      # selected: wine package name
WX_DRIVERS_SELECTED=0

# ------------------------------------------------------- capability probe ----
wx_probe_gpu() {
    WX_GPU_VENDOR='unknown'
    WX_GPU_NAME=''

    # 1. Android / Termux: ro.hardware / ro.board.platform
    if [ "$WX_OS" = 'termux' ] || [ -f /system/build.prop ]; then
        local prop
        for prop in ro.hardware ro.board.platform ro.product.board; do
            local v=""
            v="$(getprop "$prop" 2>/dev/null || true)"
            [ -n "$v" ] || continue
            WX_GPU_NAME="$WX_GPU_NAME $v"
            case "$v" in
                *adreno*|*msm*|*sm8*|*sdm*|*kirin*|*qcom*)
                    WX_GPU_VENDOR='qualcomm' ;;
                *mali*|*Mali*) WX_GPU_VENDOR='arm' ;;
            esac
        done
        # drm devices (Termux-X11 / virgl)
        if [ "$WX_GPU_VENDOR" = 'unknown' ]; then
            local _dri
            for _dri in /dev/dri/*; do
                [ -e "$_dri" ] || continue
                WX_GPU_VENDOR='vm'
                break
            done
        fi
    fi

    # 2. Linux desktop: lspci / glxinfo
    if [ "$WX_GPU_VENDOR" = 'unknown' ]; then
        if command -v lspci >/dev/null 2>&1; then
            local pci
            pci="$(lspci 2>/dev/null | grep -iE 'vga|3d|display' | head -1)"
            WX_GPU_NAME="$pci"
            case "$pci" in
                *[Nn]vidia*) WX_GPU_VENDOR='nvidia' ;;
                *[Aa]MD*|*ATI*) WX_GPU_VENDOR='amd' ;;
                *[Ii]ntel*)  WX_GPU_VENDOR='intel' ;;
                *)           WX_GPU_VENDOR='unknown' ;;
            esac
        fi
    fi

    # 3. /sys classic fallback (ARM SoCs)
    if [ "$WX_GPU_VENDOR" = 'unknown' ] && [ -d /sys/class/misc ]; then
        if compgen -G "/sys/class/misc/*mali*" >/dev/null 2>&1; then
            WX_GPU_VENDOR='arm'
            WX_GPU_NAME='mali (/sys)'
        fi
    fi

    # 4. Adreno via /sys/class/kgsl (Qualcomm)
    if [ "$WX_GPU_VENDOR" = 'unknown' ] && [ -d /sys/class/kgsl ]; then
        WX_GPU_VENDOR='qualcomm'
        WX_GPU_NAME='adreno (/sys/class/kgsl)'
    fi

    [ -n "$WX_GPU_NAME" ] || WX_GPU_NAME='not detected'
}

wx_probe_accelerators() {
    # Vulkan loader?
    WX_VULKAN=0
    if [ "$WX_OS" = 'termux' ]; then
        [ -e "$PREFIX/lib/libvulkan.so" ] || [ -e "$PREFIX/lib/libvulkan.so.1" ] && WX_VULKAN=1
    else
        if command -v vulkaninfo >/dev/null 2>&1 || \
           ldconfig -p 2>/dev/null | grep -q 'libvulkan\.so'; then
            WX_VULKAN=1
        fi
        [ -e /usr/lib/x86_64-linux-gnu/libvulkan.so.1 ] && WX_VULKAN=1
        [ -e /usr/lib/aarch64-linux-gnu/libvulkan.so.1 ] && WX_VULKAN=1
    fi

    # OpenGL?
    WX_OPENGL=0
    if [ "$WX_OS" = 'termux' ]; then
        [ -e "$PREFIX/lib/libGL.so" ] && WX_OPENGL=1
    else
        ldconfig -p 2>/dev/null | grep -q 'libGL\.so\.1' && WX_OPENGL=1
        [ -e /usr/lib/x86_64-linux-gnu/libGL.so.1 ] && WX_OPENGL=1
    fi
}

# ----------------------------------------------------------- selection ------
wx_select_drivers() {
    # --- 1. host GPU driver
    case "$WX_GPU_VENDOR" in
        qualcomm)
            WX_DRIVER_GPU='turnip'      # Turnip is the native Adreno Vulkan driver
            ;;
        vm|unknown)
            # software / unknown: VirGL translates GL over virtio, works anywhere
            WX_DRIVER_GPU='virgl'
            ;;
        arm)
            # Mali has no good open Vulkan driver in this stack -> VirGL fallback
            WX_DRIVER_GPU='virgl'
            ;;
        intel|amd|nvidia)
            # real desktop GPU: use the distro's own Mesa (native)
            WX_DRIVER_GPU='native'
            ;;
    esac

    # Termux can never use the host's own Mesa; force a winux-provided one.
    if [ "$WX_OS" = 'termux' ] && [ "$WX_DRIVER_GPU" = 'native' ]; then
        WX_DRIVER_GPU='virgl'
    fi

    # --- 2. DirectX translation
    if [ "$WX_VULKAN" = '1' ]; then
        # VK covers both DX11 (DXVK) and DX12 (VKD3D)
        WX_DRIVER_DX='dxvk+vkd3d'
    elif [ "$WX_OPENGL" = '1' ]; then
        WX_DRIVER_DX='wined3d'           # GL fallback, no Vulkan needed
    else
        WX_DRIVER_DX='wined3d'           # best-effort
    fi

    # --- 3. Wine build
    case "$WX_ARCH" in
        amd64)
            WX_DRIVER_WINE='wine-ge-custom-8-25'   # 64-bit + WoW64
            ;;
        arm64)
            if [ "$WX_ENGINE" = 'box64' ]; then
                WX_DRIVER_WINE='wine-9.3-vanilla-wow64'
            else
                WX_DRIVER_WINE='wine-ge-custom-8-25'
            fi
            ;;
        i386|armhf|armel)
            WX_DRIVER_WINE='wine-8.0.2'            # 32-bit only
            ;;
    esac

    WX_DRIVERS_SELECTED=1
}

# ------------------------------------------------------- source mapping -----
# Where each driver comes from, per platform. This is the "pluggable" part:
# override any of these env vars to point at your own mirror.
wx_driver_source() {
    # wx_driver_source <driver>  -> prints "gitlab:<pkg>" | "apt:<pkg>" | "release:<url>"
    local d="$1"
    if [ "$WX_OS" = 'termux' ]; then
        case "$d" in
            turnip)      echo 'gitlab:turnip' ;;
            virgl)       echo 'gitlab:virgl-mesa' ;;
            dxvk)        echo 'gitlab:dxvk' ;;
            vkd3d)       echo 'gitlab:wined3d' ;;   # bundled upstream
            wined3d)     echo 'gitlab:wined3d' ;;
            wine)        echo "gitlab:$WX_DRIVER_WINE" ;;
            *)           echo "gitlab:$d" ;;
        esac
    else
        case "$d" in
            turnip)      echo 'apt:mesa-vulkan-drivers' ;;
            virgl)       echo 'apt:libgl1-mesa-dri mesa-vulkan-drivers' ;;
            native)      echo 'apt:libgl1-mesa-dri mesa-vulkan-drivers' ;;
            dxvk)        echo "release:https://github.com/doitsujin/dxvk/releases/latest" ;;
            vkd3d)       echo "release:https://github.com/HansKristian-Work/vkd3d-proton/releases/latest" ;;
            wined3d)     echo 'apt:libgl1' ;;
            wine)        echo 'apt:wine' ;;
            *)           echo "apt:$d" ;;
        esac
    fi
}

# Install whatever the selection resolved to on this platform.
wx_install_drivers() {
    [ "$WX_DRIVERS_SELECTED" = '1' ] || wx_select_drivers

    wx_info "GPU          : $WX_GPU_VENDOR ($WX_GPU_NAME)"
    wx_info "Vulkan/OpenGL: vulkan=$WX_VULKAN opengl=$WX_OPENGL"
    wx_info "GPU driver   : $WX_DRIVER_GPU"
    wx_info "DirectX layer: $WX_DRIVER_DX"
    wx_info "Wine build   : $WX_DRIVER_WINE"

    local d src
    local -a wanted=("$WX_DRIVER_GPU")
    # split dxvk+vkd3d
    IFS='+' read -ra _dx <<< "$WX_DRIVER_DX"
    wanted+=("${_dx[@]}")
    wanted+=('wine')

    local -a apt_needed=()
    for d in "${wanted[@]}"; do
        src="$(wx_driver_source "$d")"
        wx_info "  $d  <-  $src"
        case "$src" in
            apt:*)
                local pkgs="${src#apt:}"
                # shellcheck disable=SC2206
                apt_needed+=($pkgs)
                ;;
            gitlab:*)
                # fetched by package-manager (lib/package-manager.sh)
                WX_PAYLOAD_NEED="${WX_PAYLOAD_NEED:-} ${src#gitlab:}"
                ;;
            release:*)
                wx_info "    (download at install time from ${src#release:})"
                ;;
        esac
    done

    if [ "${#apt_needed[@]}" -gt 0 ] && [ "$WX_PKG_MGR" = 'apt' ]; then
        wx_info "Installing distro drivers: ${apt_needed[*]}"
        local SUDO=''
        [ "$WX_IS_ROOT" = '1' ] || { command -v sudo >/dev/null 2>&1 && SUDO='sudo'; }
        local p failed=()
        for p in "${apt_needed[@]}"; do
            $SUDO apt-get install -y --no-install-recommends "$p" >/dev/null 2>&1 || failed+=("$p")
        done
        [ "${#failed[@]}" -gt 0 ] && wx_warn "driver packages failed: ${failed[*]}"
    fi
}

wx_print_driver_plan() {
    wx_select_drivers
    echo "Driver plan for $WX_OS/$WX_ARCH:"
    echo "  GPU driver   : $WX_DRIVER_GPU   ($(wx_driver_source "$WX_DRIVER_GPU"))"
    echo "  DirectX      : $WX_DRIVER_DX"
    echo "  Wine         : $WX_DRIVER_WINE   ($(wx_driver_source wine))"
}
