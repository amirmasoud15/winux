#!/bin/bash
# winux/lib/config.sh — settings load / validate / save / migrate
#
# Design goals (stability):
#   * defaults are always present — a missing or corrupt key can never
#     break the install, it just falls back to the default
#   * values are validated against an allow-list; invalid input is rejected
#     and reported, never silently applied
#   * unknown keys are preserved (forward compatibility with newer versions)
#   * one-way migration from an existing mobox install
#
# Requires lib/platform.sh.

# shellcheck shell=bash

WX_CONFIG_DEFAULTS=''
declare -gA WX_SETTINGS=()
declare -gA WX_SETTING_TYPES=()   # key -> type for validation
WX_CONFIG_LOADED=0

# ------------------------------------------------------------- schema ------
wx_config_define_schema() {
    WX_SETTING_TYPES=(
        [engine]='enum:auto,native,box64,box86'
        [gpu_driver]='enum:auto,turnip,virgl,native'
        [dx_layer]='enum:auto,dxvk+vkd3d,wined3d'
        [wine_prefix]='path'
        [wine_version]='enum:win7,win10,win11'
        [esync]='bool'
        [dynarec]='bool'
        [dynarec_test]='bool'
        [resolution_width]='int:0..16384'
        [resolution_height]='int:0..16384'
        [dpi]='int:96..480'
        [game_paths]='pathlist'
        [log_level]='enum:quiet,info,debug,trace'
        [validate_on_start]='bool'
        [check_updates]='bool'
        [language]='str'
    )
}

# ---------------------------------------------------------- validation ------
wx_cfg_validate() {
    # wx_cfg_validate <key> <value> -> 0 valid, 1 invalid
    local key="$1" val="$2" spec="${WX_SETTING_TYPES[$1]:-}"
    [ -n "$spec" ] || return 0          # unknown key: accept, keep as-is

    local kind="${spec%%:*}"
    local rest="${spec#*:}"
    case "$kind" in
        enum)
            local IFS=','; local o
            for o in $rest; do
                [ "$val" = "$o" ] && return 0
            done
            return 1 ;;
        bool)
            case "$val" in 0|1|true|false|yes|no) return 0 ;; *) return 1 ;; esac ;;
        int)
            local lo="${rest%%..*}" hi="${rest##*..}"
            [[ "$val" =~ ^-?[0-9]+$ ]] || return 1
            [ "$val" -ge "$lo" ] && [ "$val" -le "$hi" ]
            return $? ;;
        path|pathlist|str)
            # reject control characters and NULs only
            [[ "$val" =~ [[:cntrl:]] ]] && return 1
            return 0 ;;
    esac
    return 0
}

# ------------------------------------------------------------ load/save -----
wx_config_defaults_file() {
    # resolve where defaults.conf lives (repo checkout or installed copy)
    if [ -n "${WX_LIB_LOCAL:-}" ] && [ -f "$WX_LIB_LOCAL/config/defaults.conf" ]; then
        echo "$WX_LIB_LOCAL/config/defaults.conf"
    elif [ -f "$WX_LIB_DIR/../config/defaults.conf" ]; then
        echo "$WX_LIB_DIR/../config/defaults.conf"
    elif [ -f "$WX_OPT_DIR/defaults.conf" ]; then
        echo "$WX_OPT_DIR/defaults.conf"
    else
        echo ''
    fi
}

wx_config_read_conf() {
    # wx_config_read_conf <file> <assoc-array-name>
    # populates the named associative array; ignores comments/blank lines
    local file="$1"
    local __name="$2"
    [ -r "$file" ] || return 1
    local line key val
    while IFS= read -r line || [ -n "$line" ]; do
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        [[ "$line" =~ ^[[:space:]]*$ ]] && continue
        # key = value
        if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)$ ]]; then
            key="${BASH_REMATCH[1]}"
            val="${BASH_REMATCH[2]}"
            # strip trailing comment and surrounding whitespace
            val="${val%%#*}"
            val="$(printf '%s' "$val" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
            # strip one pair of surrounding quotes
            if [[ "$val" =~ ^\"(.*)\"$ ]] || [[ "$val" =~ ^\'(.*)\'$ ]]; then
                val="${BASH_REMATCH[1]}"
            fi
            printf -v "${__name}[$key]" '%s' "$val"
        fi
    done < "$file"
    return 0
}

wx_config_init() {
    wx_config_define_schema

    local defaults_file
    defaults_file="$(wx_config_defaults_file)"

    # 1. seed from defaults
    WX_SETTINGS=()
    if [ -n "$defaults_file" ] && [ -r "$defaults_file" ]; then
        wx_config_read_conf "$defaults_file" WX_SETTINGS || true
    fi

    # 2. overlay user config (only valid values win)
    if [ -r "$WX_CONFIG_FILE" ]; then
        declare -A user=()
        if wx_config_read_conf "$WX_CONFIG_FILE" user; then
            local k v
            for k in "${!user[@]}"; do
                v="${user[$k]}"
                if wx_cfg_validate "$k" "$v"; then
                    WX_SETTINGS[$k]="$v"
                else
                    wx_warn "config: invalid value for '$k' (got '$v') — using default"
                fi
            done
        fi
    else
        # first run: materialise a config file from defaults
        mkdir -p "$(dirname "$WX_CONFIG_FILE")" 2>/dev/null || true
        if [ -n "$defaults_file" ] && [ -r "$defaults_file" ]; then
            cp "$defaults_file" "$WX_CONFIG_FILE" 2>/dev/null || true
            wx_info "created default config at $WX_CONFIG_FILE"
        fi
    fi

    WX_CONFIG_LOADED=1
    return 0
}

wx_get() {
    # wx_get <key> [fallback]
    local k="$1" fb="${2:-}"
    [ "$WX_CONFIG_LOADED" = '1' ] || wx_config_init
    printf '%s' "${WX_SETTINGS[$k]:-$fb}"
}

wx_set() {
    # wx_set <key> <value>  — validates, then persists
    local k="$1" v="$2"
    [ "$WX_CONFIG_LOADED" = '1' ] || wx_config_init
    if ! wx_cfg_validate "$k" "$v"; then
        wx_err "refusing invalid value for '$k': '$v'"
        return 1
    fi
    WX_SETTINGS[$k]="$v"
    wx_config_save
}

wx_config_save() {
    local dir; dir="$(dirname "$WX_CONFIG_FILE")"
    mkdir -p "$dir" 2>/dev/null || { wx_err "cannot write config dir $dir"; return 1; }
    local tmp="$WX_CONFIG_FILE.tmp.$$"
    {
        echo "# winux configuration — written $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
        echo "# edit by hand or via: winux config set <key> <value>"
        echo
        local k
        for k in $(printf '%s\n' "${!WX_SETTINGS[@]}" | sort); do
            printf '%s = %s\n' "$k" "${WX_SETTINGS[$k]}"
        done
    } > "$tmp" || return 1
    mv -f "$tmp" "$WX_CONFIG_FILE" || return 1
    return 0
}

wx_config_list() {
    [ "$WX_CONFIG_LOADED" = '1' ] || wx_config_init
    local k
    printf '%-22s %s\n' "KEY" "VALUE"
    printf '%-22s %s\n' "---" "-----"
    for k in $(printf '%s\n' "${!WX_SETTINGS[@]}" | sort); do
        printf '%-22s %s\n' "$k" "${WX_SETTINGS[$k]}"
    done
}

# ------------------------------------------------------------- migration ----
# Detect a previous mobox install and carry over what still makes sense.
wx_config_migrate_from_mobox() {
    local -a candidates=()
    [ -n "${PREFIX:-}" ] && candidates+=("$PREFIX/glibc/opt/mobox" "$PREFIX/opt/mobox")
    candidates+=("/opt/mobox" "$HOME/.local/share/mobox" "$HOME/.mobox")

    local c found=''
    for c in "${candidates[@]}"; do
        [ -d "$c" ] && { found="$c"; break; }
    done
    [ -n "$found" ] || return 1

    wx_info "found previous mobox install at $found — migrating settings"

    local migrated=0
    # mobox kept its menu config in a few well-known spots
    local oldconf
    for oldconf in "$found/winux.conf" "$found/config" "$found/settings"; do
        [ -r "$oldconf" ] || continue
        declare -A old=()
        if wx_config_read_conf "$oldconf" old; then
            local k v
            for k in "${!old[@]}"; do
                v="${old[$k]}"
                wx_cfg_validate "$k" "$v" || continue
                WX_SETTINGS[$k]="$v"
                migrated=$((migrated + 1))
            done
        fi
        unset old
    done

    if [ "$migrated" -gt 0 ]; then
        wx_config_save && wx_ok "migrated $migrated setting(s) from mobox"
    else
        wx_info "mobox found but no portable settings to migrate"
    fi

    # remember we have seen it, so we only do this once
    mkdir -p "$WX_CONFIG_DIR" 2>/dev/null
    echo "$found" > "$WX_CONFIG_DIR/mobox-migrated" 2>/dev/null
    return 0
}
