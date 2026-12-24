#!/bin/bash
# winux/lib/payload.sh — multi-source payload resolution + preflight
#
# WHY THIS EXISTS
# Upstream mobox fetches everything from a single GitLab project that has
# since been archived. If that project disappears (or is unreachable),
# the whole tool is dead with no fallback.
#
# Winux therefore treats payload sources as an ordered list and probes
# them BEFORE installing, so the user finds out in 2 seconds — not after
# 5 minutes of partial install — whether anything can work at all.
#
# Sources (first reachable wins):
#   github  — maintained upstream releases with published sha256
#   gitlab  — legacy mobox payload (archived upstream)
#   local   — offline payload/ directory shipped next to the installer
#
# Requires lib/platform.sh.

# shellcheck shell=bash

# ---- source registry -------------------------------------------------------
# Each source declares how to test reachability and how to fetch.
WX_PAYLOAD_ORDER="${WX_PAYLOAD_ORDER:-github,gitlab,local}"

WX_SRC_GITHUB_API="${WX_SRC_GITHUB_API:-https://api.github.com}"
WX_SRC_GITHUB_REL="${WX_SRC_GITHUB_REL:-https://github.com}"
WX_SRC_GITLAB_API="${WX_SRC_GITLAB_API:-https://gitlab.com/api/v4}"
WX_GITLAB_PROJECT="${WX_GITLAB_PROJECT:-52465323}"

# Wine builds used on native x86 hosts (maintained, sha256 published)
WX_WINE_GITHUB_REPO="${WX_WINE_GITHUB_REPO:-Kron4ek/Wine-Builds}"
WX_BOX64_GITHUB_REPO="${WX_BOX64_GITHUB_REPO:-ptitSeb/box64}"

# ---- reachability ----------------------------------------------------------
wx_url_reachable() {
    # wx_url_reachable <url>  -> 0 if HTTP 2xx/3xx
    local url="$1" code
    if command -v curl >/dev/null 2>&1; then
        code="$(curl -sIL -o /dev/null -w '%{http_code}' --connect-timeout 6 \
                --max-time 12 "$url" 2>/dev/null || echo 000)"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --spider --timeout=8 "$url" 2>/dev/null && code=200 || code=000
    else
        return 1
    fi
    case "$code" in
        2??|3??) return 0 ;;
        *)       return 1 ;;
    esac
}

wx_host_of() { # crude host extractor
    printf '%s' "$1" | sed -E 's|^[a-z]+://([^/]+).*|\1|'
}

# ---- preflight -------------------------------------------------------------
# Probes every source and prints a table. Returns 0 if at least one
# source that can supply the payload is reachable.
wx_payload_preflight() {
    local want_any=0
    local -A status=()

    wx_info "Payload source preflight"

    # github
    if wx_url_reachable "$WX_SRC_GITHUB_API" && \
       wx_url_reachable "$WX_SRC_GITHUB_REL"; then
        status[github]='OK'
        want_any=1
    else
        status[github]='BLOCKED'
    fi

    # gitlab
    if wx_url_reachable "$WX_SRC_GITLAB_API"; then
        status[gitlab]='OK'
        want_any=1
    else
        status[gitlab]='BLOCKED'
    fi

    # local
    if [ -n "${WX_LIB_LOCAL:-}" ] && [ -d "$WX_LIB_LOCAL/payload" ]; then
        status[local]='OK'
        want_any=1
    else
        status[local]='absent'
    fi

    local s
    for s in github gitlab local; do
        local mark
        case "${status[$s]}" in
            OK)      mark=$'\033[32mOK\033[0m' ;;
            BLOCKED) mark=$'\033[31mBLOCKED\033[0m' ;;
            *)       mark=$'\033[2mabsent\033[0m' ;;
        esac
        printf '    %-8s %b\n' "$s" "$mark"
    done

    if [ "$want_any" = '1' ]; then
        wx_ok "at least one payload source is reachable"
        return 0
    fi

    wx_err "NO payload source is reachable."
    wx_err "Winux cannot install anything without one of:"
    wx_err "  - github.com / api.github.com   (Wine + Box64 releases)"
    wx_err "  - gitlab.com                    (legacy mobox payload)"
    wx_err "  - a local payload/ dir next to the installer"
    wx_err "Set WX_PAYLOAD_SOURCE=local and provide payload/, or fix networking."
    return 1
}

# ---- pick a source ---------------------------------------------------------
wx_payload_pick() {
    # honour explicit override first
    case "${WX_PAYLOAD_SOURCE:-auto}" in
        github|gitlab|local) printf '%s' "$WX_PAYLOAD_SOURCE"; return 0 ;;
        none)                printf 'none'; return 0 ;;
    esac

    local IFS=',' s
    for s in $WX_PAYLOAD_ORDER; do
        case "$s" in
            github)
                wx_url_reachable "$WX_SRC_GITHUB_API" && \
                wx_url_reachable "$WX_SRC_GITHUB_REL" && { printf 'github'; return 0; } ;;
            gitlab)
                wx_url_reachable "$WX_SRC_GITLAB_API" && { printf 'gitlab'; return 0; } ;;
            local)
                [ -n "${WX_LIB_LOCAL:-}" ] && [ -d "$WX_LIB_LOCAL/payload" ] && \
                { printf 'local'; return 0; } ;;
        esac
    done
    printf 'none'
    return 1
}

# ---- wine asset resolution -------------------------------------------------
# Map winux arch -> the Kron4ek asset name.
wx_wine_asset_for_arch() {
    local tag="$1"
    case "$WX_ARCH" in
        amd64)  printf 'wine-%s-amd64-wow64.tar.xz' "$tag" ;;
        i386)   printf 'wine-%s-x86.tar.xz' "$tag" ;;
        arm64|armhf|armel)
                # no prebuilt ARM wine in this repo; caller must fall back
                return 1 ;;
        *)      return 1 ;;
    esac
}

# Resolve the latest wine release tag from the GitHub API.
wx_wine_latest_tag() {
    curl -fsSL --connect-timeout 8 --max-time 20 \
        "$WX_SRC_GITHUB_API/repos/$WX_WINE_GITHUB_REPO/releases/latest" \
        2>/dev/null | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
        | head -1
}

# ---- fetch -----------------------------------------------------------------
wx_payload_fetch() {
    local src="$1"
    case "$src" in
        none)
            wx_err "no usable payload source"
            return 1 ;;
        local)
            if [ -n "${WX_LIB_LOCAL:-}" ] && [ -d "$WX_LIB_LOCAL/payload" ]; then
                wx_info "copying local payload"
                cp -R "$WX_LIB_LOCAL/payload/." "$WX_PREFIX/" || return 1
                wx_ok "local payload installed"
                return 0
            fi
            wx_err "local payload/ not found"
            return 1 ;;
        github)
            wx_payload_fetch_github ;;
        gitlab)
            wx_payload_fetch_gitlab ;;
        *)
            wx_err "unknown payload source '$src'"
            return 1 ;;
    esac
}

wx_payload_fetch_github() {
    # Native x86 hosts get a real Wine build straight from GitHub.
    # ARM hosts have no prebuilt Wine here -> report honestly instead of
    # pretending.
    if [ "$WX_ARCH" != 'amd64' ] && [ "$WX_ARCH" != 'i386' ]; then
        wx_warn "no prebuilt Wine for '$WX_ARCH' in $WX_WINE_GITHUB_REPO"
        wx_warn "ARM hosts need the GitLab payload (WX_PAYLOAD_SOURCE=gitlab)"
        return 1
    fi

    local tag asset tmp
    tag="$(wx_wine_latest_tag)"
    [ -n "$tag" ] || { wx_err "cannot query GitHub releases"; return 1; }
    asset="$(wx_wine_asset_for_arch "$tag")" || { wx_err "no asset for $WX_ARCH"; return 1; }

    tmp="$(mktemp -d)"
    wx_info "Wine $tag -> $asset"

    if ! curl -fsSL --connect-timeout 15 --max-time 600 --retry 3 \
              -o "$tmp/$asset" \
              "$WX_SRC_GITHUB_REL/$WX_WINE_GITHUB_REPO/releases/download/$tag/$asset"; then
        wx_err "download failed (release CDN unreachable?)"
        rm -rf "$tmp"; return 1
    fi

    # verify sha256 when the release publishes checksums
    if curl -fsSL --connect-timeout 8 --max-time 60 \
            -o "$tmp/sha256sums.txt" \
            "$WX_SRC_GITHUB_REL/$WX_WINE_GITHUB_REPO/releases/download/$tag/sha256sums.txt" 2>/dev/null; then
        if ( cd "$tmp" && grep -F "$asset" sha256sums.txt | sha256sum -c - >/dev/null 2>&1 ); then
            wx_ok "sha256 verified"
        else
            wx_err "sha256 MISMATCH — refusing to install"
            rm -rf "$tmp"; return 1
        fi
    else
        wx_warn "no checksums published — skipping integrity check"
    fi

    mkdir -p "$WX_PREFIX"
    tar -xf "$tmp/$asset" -C "$WX_PREFIX" || { wx_err "extract failed"; rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    wx_ok "Wine installed into $WX_PREFIX"
    return 0
}

wx_payload_fetch_gitlab() {
    local url="$WX_SRC_GITLAB_API/projects/$WX_GITLAB_PROJECT/repository/files/package-manager/raw?ref=main"
    local tmp; tmp="$(mktemp -d)"
    if ! curl -fsSL --connect-timeout 10 --max-time 60 --retry 3 \
              -o "$tmp/package-manager" "$url"; then
        wx_err "cannot download package-manager from GitLab"
        rm -rf "$tmp"; return 1
    fi
    mkdir -p "$WX_OPT_DIR"
    install -m 0644 "$tmp/package-manager" "$WX_OPT_DIR/package-manager.sh"
    rm -rf "$tmp"
    wx_ok "legacy package-manager installed"
    return 0
}
