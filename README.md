# Winux — mobox for Debian

**Run Windows applications and games on Debian / Ubuntu, using Wine + DXVK.**

This is an updated, Debian-native take on
[mobox](https://github.com/olegos2/mobox) (archived June 2025).

---

## Install

```bash
git clone https://github.com/amirmasoud15/winux.git
cd winux
bash install-debian
```

That's it. It will:

1. install `wine`, `dxvk`, Mesa and Vulkan from **apt** (your distro's own packages)
2. create a Wine prefix at `~/.local/share/mobox/prefix`
3. copy DXVK into the prefix so DirectX 9/10/11 runs on Vulkan
4. install a `mobox` command into `~/.local/bin`

Then:

```bash
mobox /path/to/game.exe     # run a Windows app
mobox doctor                # diagnose the setup
mobox shell                 # wine command prompt
mobox uninstall             # remove everything it created
```

---

## Why this is different from upstream mobox

Upstream mobox targets **Termux on ARM phones**. That shapes everything it does:

| | upstream mobox | this |
|---|---|---|
| Payload | prebuilt binaries from GitLab, compiled against Termux paths | **your distro's apt packages** |
| CPU translation | box64/box86 (x86 → ARM) always | **only on ARM**; x86_64 runs natively |
| Paths | `/data/data/com.termux/files/usr/glibc` | standard FHS (`~/.local/share/mobox`) |
| Network | GitLab must be up | Debian mirrors only |
| Failure mode | silent (`&>/dev/null`) | every step logged to `install.log` |

On an `x86_64` Debian box **box64 is not needed at all** — the CPU already
speaks x86, so Wine runs Windows code directly. Most of mobox's machinery
exists only because phones are ARM.

### ARM Debian (arm64 / armhf)

`install-debian` still installs Wine, but x86 games additionally need
[box64](https://github.com/ptitSeb/box64). It detects this and tells you
instead of failing silently.

---

## Architectures & distributions

| | supported |
|---|---|
| **Arch** | `amd64` ✅ native · `i386` ✅ native · `arm64`/`armhf` ⚠️ needs box64 |
| **Distros** | Debian 11/12/13, Ubuntu 20.04–24.04, Mint, Pop!_OS, Kali, Raspbian |

Anything with `/etc/debian_version` and `apt-get` will be attempted;
anything else is rejected with a clear message rather than half-installing.

---

## What is verified, and what is not

Being straight about this, because it matters:

| | status |
|---|---|
| Installer logic, paths, prefix creation, launcher, error handling | ✅ **verified** — `tests/test-debian.sh`, 9 checks |
| `bash -n` on all scripts | ✅ verified |
| Rejection of non-Debian systems | ✅ verified |
| **Installing real wine via apt** | ❌ **not verified here** — this sandbox cannot reach `deb.debian.org` |
| **Running an actual `.exe`** | ❌ **not verified here** — requires wine, which requires apt |

The test suite splits these into **Tier A** (verifiable anywhere, must pass)
and **Tier B** (needs a real Debian with network), and prints exactly which
tiers ran. Tier B was skipped during development for the reason above.

**To verify Tier B on your machine:**

```bash
sudo apt install wine -y
bash tests/test-debian.sh      # Tier B should now run
mobox /path/to/some.exe
```

---

## Repository layout

```
install-debian          ← the Debian installer (start here)
install                 ← original cross-platform installer (Termux + multi-distro)
lib/                    ← platform, engine, driver, config, package-manager modules
config/defaults.conf    ← documented settings
tests/test-debian.sh    ← Tier A / Tier B honest test suite
tests/run-tests.sh      ← library-level regression suite (42 checks)
patches/                ← upstream Wine/Box64 Termux patches (kept for reference)
components/             ← Termux-X11, Input Bridge (Termux only)
```

---

## Settings

`~/.config/winux/winux.conf` — validated on write; invalid values are
rejected, missing/corrupt values fall back to defaults.

```bash
winux config list
winux config set dpi 144
```

See [`config/defaults.conf`](config/defaults.conf).

---

## Tests

```bash
bash tests/test-debian.sh    # installer: Tier A + Tier B
bash tests/run-tests.sh      # libraries: 42 checks
```

`shellcheck -S warning` passes with zero warnings.

---

## Credits

- **[olegos2/mobox](https://github.com/olegos2/mobox)** — original project.
  Upstream ships **no license**, so this fork inherits that status.
- [Wine](https://www.winehq.org/) — Windows compatibility layer
- [DXVK](https://github.com/doitsujin/dxvk) — DirectX 9/10/11 → Vulkan
- [Box64](https://github.com/ptitSeb/box64) — x86→ARM translation (ARM hosts only)
- [Kron4ek/Wine-Builds](https://github.com/Kron4ek/Wine-Builds) — reference builds
