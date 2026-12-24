#!/bin/bash
# winux/tests/run-tests.sh — regression suite
# Run:  bash tests/run-tests.sh
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0; FAIL=0

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
check(){ # check <desc> <actual> <expected>
    if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi
}

echo "=== 1. syntax (bash -n) ==="
for f in "$REPO/install" "$REPO"/lib/*.sh "$REPO"/tests/*.sh; do
    [ -f "$f" ] || continue
    if bash -n "$f" 2>/dev/null; then ok "syntax $(basename "$f")"
    else bad "syntax $(basename "$f")"; fi
done

echo
echo "=== 2. architecture mapping ==="
arch_test() {
    local m="$1" want="$2" got
    # shellcheck disable=SC1090
    . "$REPO/lib/platform.sh"
    if wx_detect_arch "$m"; then got="$WX_ARCH"; else got="REJECTED"; fi
    check "arch $m" "$got" "$want"
}
arch_test x86_64  amd64
arch_test amd64   amd64
arch_test aarch64 arm64
arch_test arm64   arm64
arch_test i686    i386
arch_test i386    i386
arch_test armv7l  armhf
arch_test armv6l  armel
arch_test riscv64 REJECTED
arch_test ppc64le REJECTED

echo
echo "=== 3. manifest path security (pm_safe_path) ==="
# shellcheck disable=SC1090
. "$REPO/lib/platform.sh"
WX_PREFIX=/opt/winux/usr
# shellcheck disable=SC1090
. "$REPO/lib/package-manager.sh"
evil_blocked=0
for p in "../../etc/passwd" ".." "/etc/shadow" "foo/../../../etc" \
         "a/.." "../lib/evil.so" "ok/../../escape" ""; do
    if pm_safe_path "$p"; then bad "evil path accepted: [$p]"
    else evil_blocked=$((evil_blocked+1)); fi
done
check "all 8 evil paths blocked" "$evil_blocked" "8"

good_ok=0
for p in "opt/scripts/winux" "lib/x86_64-linux-gnu/libc.so.6" "bin/wine" \
         "share/winux/config" "a/b/c/file.txt"; do
    if pm_safe_path "$p"; then good_ok=$((good_ok+1)); else bad "good path rejected: [$p]"; fi
done
check "all 5 good paths allowed" "$good_ok" "5"

echo
echo "=== 4. config validation ==="
# shellcheck disable=SC1090
. "$REPO/lib/config.sh"
wx_config_define_schema
v_ok=0
for t in "engine:box64" "gpu_driver:turnip" "esync:1" "dpi:144" \
         "log_level:debug" "dynarec_test:false"; do
    k="${t%%:*}"; v="${t#*:}"
    if wx_cfg_validate "$k" "$v"; then v_ok=$((v_ok+1)); else bad "valid rejected: $k=$v"; fi
done
check "6 valid values accepted" "$v_ok" "6"

v_bad=0
for t in "engine:qemu" "gpu_driver:rtx9000" "esync:maybe" "dpi:99999" \
         "log_level:shout" "resolution_width:-5"; do
    k="${t%%:*}"; v="${t#*:}"
    if wx_cfg_validate "$k" "$v"; then bad "invalid accepted: $k=$v"
    else v_bad=$((v_bad+1)); fi
done
check "6 invalid values blocked" "$v_bad" "6"

echo
echo "=== 5. engine selection ==="
# shellcheck disable=SC1090
. "$REPO/lib/engine.sh"
eng_test() { WX_ARCH="$1"; unset WX_ENGINE_OVERRIDE; wx_resolve_engine; check "engine $1" "$WX_ENGINE" "$2"; }
eng_test amd64 native
eng_test i386  native
eng_test arm64 box64
eng_test armhf box86
eng_test armel box86

echo
echo "=== 6. driver selection ==="
# shellcheck disable=SC1090
. "$REPO/lib/drivers.sh"
drv_test() {
    WX_OS="$1"; WX_ARCH="$2"; WX_GPU_VENDOR="$3"; WX_VULKAN="$4"; WX_OPENGL="$5"
    WX_ENGINE="${6:-box64}"
    wx_select_drivers
    check "gpu $1/$2/$3" "$WX_DRIVER_GPU" "$7"
}
drv_test termux arm64 qualcomm 1 0 box64 turnip
drv_test termux arm64 arm      0 1 box64 virgl
drv_test termux arm64 unknown  0 1 box64 virgl
drv_test debian amd64 intel    1 1 box64 native
drv_test debian amd64 nvidia   1 1 box64 native
drv_test debian amd64 unknown  0 1 box64 virgl
drv_test debian i386  intel    0 1 native native

echo
echo "=== 7. launcher smoke ==="
out="$(bash "$REPO/lib/winux-launcher.sh" --version 2>&1)"
check "launcher --version" "$out" "winux 1.0.0"
if bash "$REPO/lib/winux-launcher.sh" status >/dev/null 2>&1; then ok "launcher status"
else bad "launcher status"; fi
if bash "$REPO/lib/winux-launcher.sh" doctor >/dev/null 2>&1; then ok "launcher doctor"
else bad "launcher doctor"; fi
if bash "$REPO/lib/winux-launcher.sh" config list >/dev/null 2>&1; then ok "launcher config list"
else bad "launcher config list"; fi
# invalid value must be rejected with non-zero exit
bash "$REPO/lib/winux-launcher.sh" config set dpi 99999 >/dev/null 2>&1
check "invalid config set exit code" "$?" "1"

echo
echo "=== 8. menu smoke (about + exit) ==="
menu_out="$(printf '5\n0\n' | timeout 20 bash "$REPO/lib/winux-launcher.sh" 2>&1)"
if grep -q "bye." <<< "$menu_out"; then
    ok "menu opens and exits"
else
    bad "menu opens and exits"
fi

echo
echo "=================================="
echo "  PASS: $PASS   FAIL: $FAIL"
echo "=================================="
[ "$FAIL" = "0" ] || exit 1
exit 0
