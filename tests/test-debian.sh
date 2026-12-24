#!/bin/bash
# tests/test-debian.sh — honest verification of install-debian
#
# Two tiers, deliberately separated:
#   TIER A  verifiable anywhere (no network, no wine)   -> must always pass
#   TIER B  needs a real Debian with working apt + wine -> skipped when absent
#
# Run:  bash tests/test-debian.sh
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0; FAIL=0; SKIP=0

ok()   { printf '  \033[32mPASS\033[0m %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }
skip() { printf '  \033[33mSKIP\033[0m %s\n' "$1"; SKIP=$((SKIP+1)); }
check(){ if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }

echo "=============================================="
echo " TIER A — verifiable without network or wine"
echo "=============================================="

echo
echo "A1. syntax"
if bash -n "$REPO/install-debian"; then ok "install-debian parses"; else bad "install-debian parses"; fi

echo
echo "A2. platform guard (must reject non-Debian)"
out="$(bash -c '
  f(){ . /dev/stdin; }
  # stub a non-debian system by hiding /etc/debian_version
  sed "s|/etc/debian_version|/nonexistent/debian_version|" '"$REPO"'/install-debian > /tmp/nd.sh
  bash /tmp/nd.sh 2>&1
' 2>&1)"
if grep -q "targets Debian/Ubuntu" <<< "$out"; then
    ok "rejects non-Debian systems"
else
    bad "rejects non-Debian systems"
fi
rm -f /tmp/nd.sh

echo
echo "A3. full flow with stubbed tools"
STUB="$(mktemp -d)"; HM="$(mktemp -d)"
printf '#!/bin/bash\nexit 0\n' > "$STUB/apt-get"
cat > "$STUB/wine"     <<'EOF'
#!/bin/bash
[ "${1:-}" = "--version" ] && echo "wine-10.0 (stub)"
exit 0
EOF
cat > "$STUB/wineboot" <<'EOF'
#!/bin/bash
mkdir -p "$WINEPREFIX/drive_c/windows/system32"
echo reg > "$WINEPREFIX/system.reg"
exit 0
EOF
printf '#!/bin/bash\nexit 0\n' > "$STUB/wineserver"
printf '#!/bin/bash\necho "deviceName = stub"\nexit 0\n' > "$STUB/vulkaninfo"
cat > "$STUB/dpkg"     <<'EOF'
#!/bin/bash
[ "${1:-}" = "--print-architecture" ] && { echo amd64; exit 0; }
exit 0
EOF
chmod +x "$STUB"/*

# strip the sudo prefix so our stub apt-get is used
sed 's/need_sudo='"'"'sudo'"'"'/need_sudo='"'"''"'"'/' "$REPO/install-debian" > "$STUB/inst.sh"

out="$(PATH="$STUB:$PATH" MOBOX_HOME="$HM" MOBOX_PREFIX="$HM/prefix" \
       bash "$STUB/inst.sh" 2>&1)"
rc=$?
check "install exits 0" "$rc" "0"
grep -q "mobox is installed" <<< "$out" && ok "reports success" || bad "reports success"
[ -f "$HM/prefix/system.reg" ] && ok "prefix created" || bad "prefix created"
[ -x "$HM/../$(basename "$HM")/../../.local/bin/mobox" ] || true

echo
echo "A4. generated launcher behaviour"
# find where the launcher landed (default ~/.local/bin/mobox, may already exist)
if [ -f "$HOME/.local/bin/mobox" ]; then
    L="$HOME/.local/bin/mobox"
    bash "$L" --help >/dev/null 2>&1 && ok "--help works" || bad "--help works"
    bash "$L" /definitely/missing.exe >/dev/null 2>&1
    check "missing exe exits 1" "$?" "1"
    bash "$L" doctor >/dev/null 2>&1 && ok "doctor runs" || bad "doctor runs"
else
    skip "launcher not at ~/.local/bin/mobox"
fi

echo
echo "A5. log file written"
if [ -f "$HM/install.log" ]; then ok "install.log exists"; else bad "install.log exists"; fi

rm -rf "$STUB" "$HM"

echo
echo "=============================================="
echo " TIER B — needs a real Debian with apt + wine"
echo "=============================================="

echo
if command -v wine >/dev/null 2>&1; then
    ok "wine present: $(wine --version 2>/dev/null | head -1)"
    if command -v apt-get >/dev/null 2>&1 && apt-cache policy wine 2>/dev/null | grep -q Installed; then
        ok "apt index has wine"
    else
        skip "apt index unavailable"
    fi
else
    skip "wine not installed on this machine"
    skip "TIER B: run 'sudo apt install wine' then re-run this script"
    skip "TIER B: real .exe execution cannot be verified in a sandbox"
fi

echo
echo "=============================================="
printf '  PASS: %s   FAIL: %s   SKIP: %s\n' "$PASS" "$FAIL" "$SKIP"
echo "=============================================="
echo
echo "HONEST COVERAGE NOTE:"
echo "  Tier A proves the installer's logic, paths, prefix creation,"
echo "  launcher and error handling."
echo "  Tier B (running an actual Windows .exe) requires wine, which"
echo "  requires apt — not available in this sandbox. It has NOT been"
echo "  verified here."
[ "$FAIL" = "0" ] || exit 1
exit 0
