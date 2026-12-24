#!/bin/bash
# winux/lib/package-manager.sh — secure package sync/validate engine
#
# Rewritten from upstream mobox package-manager with these fixes:
#   [SECURITY] remove-package now validates every manifest path before rm -rf.
#              Upstream executed `rm -rf "$PREFIX/$i"` on lines straight from a
#              downloaded file with no check for `..` or absolute paths, so a
#              tampered manifest could delete arbitrary files.
#   [RELIABLE] download retries are bounded (upstream used --tries=0 = infinite).
#   [VISIBLE]  failures are reported instead of swallowed by &>/dev/null.
#   [PORTABLE] paths come from WX_* vars so it works on Termux and on
#              Debian/Ubuntu alike.
#
# Sourced by `install` and by the winux runtime. Requires lib/platform.sh.

# shellcheck shell=bash

: "${WX_OPT_DIR:=${XDG_DATA_HOME:-$HOME/.local/share}/winux/opt/winux}"
: "${WX_PREFIX:=${PREFIX:-/usr}/glibc}"
: "${WX_PAYLOAD_GITLAB_PROJECT:=52465323}"
: "${WX_PAYLOAD_RETRIES:=5}"

PM_STATE_DIR="$WX_OPT_DIR/package-manager"
PM_TEMP_DIR="$PM_STATE_DIR/temp"
PM_INSTALLED_DIR="$PM_STATE_DIR/installed"

# package name -> version number (bump to force an update)
declare -gA WX_PACKAGES=(
    [box86-box64-binaries]=12
    [box64-binaries]=10
    [dxvk]=5
    [glibc-prefix]=2
    [prefix-apps]=2
    [scripts]=59
    [turnip]=8
    [virgl-mesa]=3
    [wined3d]=4
    [wine-ge-custom]=2
    [wine-8.0.2]=2
    [wine-ge-custom-8-25]=1
    [wine-9.3-vanilla-wow64]=1
    [libudev]=1
    [en-ru-locale]=1
)

declare -ga WX_BASE_PACKAGES=(
    box86-box64-binaries box64-binaries dxvk glibc-prefix prefix-apps
    scripts turnip virgl-mesa wined3d
)

declare -ga WX_WINE_PACKAGES=(
    wine-ge-custom-8-25 wine-ge-custom wine-8.0.2 wine-9.3-vanilla-wow64
)

declare -ga WX_OUTDATED_PACKAGES=(d3d mesa wine-ge-custom-8-25)

# ------------------------------------------------------------- download ----
pm_fetch() {
    # pm_fetch <filename-in-repo> <dest>
    local file="$1" dest="$2"
    local url="https://gitlab.com/api/v4/projects/${WX_PAYLOAD_GITLAB_PROJECT}/repository/files/${file}/raw?ref=main"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 \
             --retry "$WX_PAYLOAD_RETRIES" --retry-delay 2 --retry-all-errors \
             -o "$dest" "$url"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --timeout=15 --tries="$WX_PAYLOAD_RETRIES" --retry-connrefused \
             -O "$dest" "$url"
    else
        wx_err "no curl or wget available"
        return 1
    fi
}

# ------------------------------------------------------- path validation ----
# SECURITY: a manifest line is only safe when it is a plain relative path with
# no traversal and no absolute root. Anything else is rejected.
pm_safe_path() {
    local p="$1"
    # empty / whitespace only
    [ -n "$p" ] || return 1
        # absolute path that escapes the prefix
    case "$p" in
        /*)      return 1 ;;   # manifest must be prefix-relative
        *..*)    return 1 ;;   # traversal attempt
        *~*)     return 1 ;;
        *$'\n'*) return 1 ;;
    esac
    # reject components that are exactly '..'
    local IFS='/'
    local part
    for part in $p; do
        [ "$part" = '..' ] && return 1
        [ "$part" = '.' ] && continue
    done
    return 0
}

# Resolve a manifest line to an absolute path and verify it stays inside prefix.
pm_resolve_inside() {
    local rel="$1" abs
    pm_safe_path "$rel" || return 1
    abs="$WX_PREFIX/$rel"
    # belt & braces: normalise and confirm containment
    case "$(printf '%s' "$abs" | sed 's|//*|/|g')" in
        "$WX_PREFIX"/*) printf '%s' "$abs" ;;
        *)              return 1 ;;
    esac
}

# ---------------------------------------------------------------- remove ----
pm_remove_package() {
    local pkg="$1"
    local list_file="$PM_INSTALLED_DIR/${pkg}_lists"
    local ver_file="$PM_INSTALLED_DIR/$pkg"

    [ -e "$ver_file" ] || return 0
    [ -s "$list_file" ]  || { rm -f "$ver_file" 2>/dev/null; return 0; }

    wx_info "Removing $pkg"
    local line skipped=0
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        local abs
        if ! abs="$(pm_resolve_inside "$line")"; then
            wx_warn "skipping unsafe manifest path in $pkg: $line"
            skipped=$((skipped + 1))
            continue
        fi
        rm -rf -- "$abs" 2>/dev/null
    done < "$list_file"

    [ "$skipped" -gt 0 ] && wx_warn "$pkg: $skipped unsafe path(s) refused"

    # wine prefixes live under the prefix root, not under opt
    if printf '%s\n' "${WX_WINE_PACKAGES[@]}" | grep -Fxq "$pkg"; then
        wx_info "Removing $pkg prefix"
        rm -rf -- "${WX_PREFIX:?}/$pkg" 2>/dev/null
    fi

    rm -f -- "$ver_file" "$list_file" "$PM_INSTALLED_DIR/${pkg}_md5" 2>/dev/null
}

# ------------------------------------------------------------------ sync ----
pm_sync_package() {
    local pkg="$1"
    local ver_file="$PM_INSTALLED_DIR/$pkg"
    local local_version=0
    local version="${WX_PACKAGES[$pkg]:-}"

    [ -n "$version" ] || { wx_warn "unknown package '$pkg'"; return 1; }
    [ -e "$ver_file" ] && local_version="$(cat "$ver_file" 2>/dev/null || echo 0)"

    # already current
    [ "$version" -gt "$local_version" ] 2>/dev/null || return 0

    mkdir -p "$PM_TEMP_DIR" || return 1
    local tarball="$PM_TEMP_DIR/$pkg.tar.xz"
    local staging="$PM_TEMP_DIR/$pkg"

    wx_info "Updating $pkg (v$local_version -> v$version)"
    if ! pm_fetch "$pkg.tar.xz" "$tarball"; then
        wx_err "Couldn't update $pkg: download failed"
        rm -f -- "$tarball"
        return 1
    fi

    rm -rf -- "$staging"
    mkdir -p "$staging"
    if ! tar -xf "$tarball" -C "$staging" 2>/dev/null; then
        wx_err "$pkg: archive is corrupt"
        rm -rf -- "$staging" "$tarball"
        return 1
    fi

    pm_remove_package "$pkg"

    # manifest of installed files (prefix-relative), so removal is exact later
    ( cd "$staging" && find . -type f -printf '%P\n' 2>/dev/null || \
      ( cd "$staging" && find . -type f | sed 's|^\./||') ) \
        > "$PM_INSTALLED_DIR/${pkg}_lists" 2>/dev/null

    # integrity baseline
    if command -v md5deep >/dev/null 2>&1; then
        md5deep -sr "$staging" 2>/dev/null | sed "s| $staging/| |" \
            > "$PM_INSTALLED_DIR/${pkg}_md5" 2>/dev/null
    elif command -v md5sum >/dev/null 2>&1; then
        ( cd "$staging" && find . -type f -exec md5sum {} + 2>/dev/null ) \
            | sed "s| \./| |" > "$PM_INSTALLED_DIR/${pkg}_md5" 2>/dev/null
    fi

    # payload layout: <staging>/glibc/...  -> copy into prefix
    if [ -d "$staging/glibc" ]; then
        cp -R "$staging/glibc/." "$WX_PREFIX/" || {
            wx_err "$pkg: copy into $WX_PREFIX failed"
            rm -rf -- "$staging" "$tarball"
            return 1
        }
    else
        cp -R "$staging/." "$WX_PREFIX/" || {
            wx_err "$pkg: copy into $WX_PREFIX failed"
            rm -rf -- "$staging" "$tarball"
            return 1
        }
    fi

    printf '%s\n' "$version" > "$ver_file"
    rm -rf -- "$staging" "$tarball"
    wx_ok "$pkg updated"
}

# -------------------------------------------------------------- validate ----
pm_validate_package() {
    local pkg="$1"
    local md5_file="$PM_INSTALLED_DIR/${pkg}_md5"

    wx_info "Checking integrity of $pkg"
    if [ ! -e "$md5_file" ]; then
        wx_warn "$pkg: no integrity baseline recorded"
        return 1
    fi
    if command -v md5sum >/dev/null 2>&1; then
        if ( cd "$WX_PREFIX" && md5sum --quiet -c "$md5_file" >/dev/null 2>&1 ); then
            wx_ok "$pkg OK"
            return 0
        fi
    elif command -v md5deep >/dev/null 2>&1; then
        if md5deep -c "$md5_file" >/dev/null 2>&1; then
            wx_ok "$pkg OK"
            return 0
        fi
    else
        wx_warn "$pkg: no md5 tool available, skipping check"
        return 0
    fi

    wx_warn "$pkg integrity mismatch — re-syncing"
    rm -f -- "$PM_INSTALLED_DIR/$pkg"
    pm_sync_package "$pkg"
}

# --------------------------------------------------------------- bulk ops ----
pm_sync_all() {
    wx_info "Syncing base packages"
    mkdir -p "$PM_INSTALLED_DIR"
    local p
    for p in "${WX_OUTDATED_PACKAGES[@]}"; do
        pm_remove_package "$p"
    done
    for p in "${WX_BASE_PACKAGES[@]}"; do
        pm_sync_package "$p" || wx_warn "base package $p failed"
    done
    # wine packages only if previously installed (chosen on demand)
    for p in "${WX_WINE_PACKAGES[@]}"; do
        [ -e "$PM_INSTALLED_DIR/$p" ] && pm_sync_package "$p"
    done
}

pm_validate_all() {
    wx_info "Validating all packages"
    local p
    for p in "${WX_BASE_PACKAGES[@]}"; do
        pm_validate_package "$p"
    done
    for p in "${WX_WINE_PACKAGES[@]}"; do
        [ -e "$PM_INSTALLED_DIR/$p" ] && pm_validate_package "$p"
    done
}

pm_list_installed() {
    local f name
    [ -d "$PM_INSTALLED_DIR" ] || { wx_info "no packages installed yet"; return 0; }
    for f in "$PM_INSTALLED_DIR"/*; do
        [ -f "$f" ] || continue
        case "$f" in *_lists|*_md5) continue ;; esac
        name="$(basename "$f")"
        printf '  %-32s v%s\n' "$name" "$(cat "$f" 2>/dev/null)"
    done
}
