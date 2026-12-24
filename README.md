# Winux

**Run Windows applications and games on Linux — from ARM phones to x86 desktops.**

Winux is a cross-platform rework of [mobox](https://github.com/olegos2/mobox)
that runs Windows software through **Wine**, accelerated by **DXVK / VKD3D**
and translated to your CPU with **Box64 / Box86** when needed.

| | |
|---|---|
| **Distributions** | Debian, Ubuntu (+ Mint, Pop!_OS, Kali, Raspbian, Neon…), Fedora, Arch, openSUSE, Termux |
| **Architectures** | `amd64` · `arm64` · `i386` · `armhf` · `armel` |
| **Engines** | native (x86 hosts) · Box64 (arm64) · Box86 (armhf) |
| **GPU drivers** | Turnip (Adreno) · Mesa VirGL · distro Mesa |
| **DirectX** | DXVK + VKD3D (Vulkan) · wined3d (OpenGL fallback) |

> **Fork note.** Winux started from `olegos2/mobox` (archived, no license).
> The installer, package manager, driver selection, settings system and the
> interactive menu have been rewritten. The upstream author's work is
> credited below.

---

## Install

### Debian / Ubuntu (and derivatives)

```bash
git clone https://github.com/amirmasoud15/winux.git
cd winux
bash install
```

The installer picks the right location automatically:

| Situation | Install path |
|---|---|
| running as root | `/opt/winux` |
| regular user | `~/.local/share/winux` |
| Termux on Android | `$PREFIX` (Termux's own path) |

Force the user-local path even as root:

```bash
WX_FORCE_USER_PATH=1 bash install
```

### Termux (Android)

```bash
pkg install git -y
git clone https://github.com/amirmasoud15/winux.git
cd winux
bash install
```

---

## Usage

```bash
winux                 # interactive menu
winux run game.exe    # launch a Windows executable directly
winux doctor          # full environment + driver report
winux status          # one-line status
winux config list     # show all settings
winux config set dpi 144
winux update          # re-sync packages
```

---

## How it chooses your drivers

Winux probes the host and picks a driver set — no manual configuration needed:

**Host GPU**

| Detected | Driver | Why |
|---|---|---|
| Qualcomm Adreno | **Turnip** | native open Vulkan driver for Adreno |
| ARM Mali / unknown / VM | **VirGL** | Mesa translation, works everywhere |
| Intel / AMD / Nvidia desktop | **distro Mesa** | your OS already ships the best one |

**DirectX**

| Capability | Layer |
|---|---|
| Vulkan available | **DXVK** (DX9–11) + **VKD3D** (DX12) |
| OpenGL only | **wined3d** |

**Execution engine**

| Host CPU | Engine |
|---|---|
| `amd64`, `i386` | **native** — no translation, fastest and most stable |
| `arm64` | **Box64** (64-bit + WoW64 for 32-bit apps) |
| `armhf`, `armel` | **Box86** (32-bit) |

Every decision is visible with `winux doctor`, and can be overridden:

```bash
winux config set gpu_driver virgl
winux config set dx_layer wined3d
WX_ENGINE_OVERRIDE=box64 winux run game.exe
```

---

## Settings

Settings live in `~/.config/winux/winux.conf` and are validated on write —
an invalid value is rejected rather than applied. Missing or corrupt values
fall back to defaults, so a broken config can never brick the install.

```bash
winux config list              # show everything
winux config get engine        # read one key
winux config set engine box64  # write one key (validated)
```

See [`config/defaults.conf`](config/defaults.conf) for all 16 settings with
documentation.

If you have an existing **mobox** install, its settings are migrated
automatically on first run.

---

## Repository layout

```
install                  installer (entry point)
lib/
  platform.sh            OS / arch / path detection
  deps.sh                multi-distro dependency installation
  engine.sh              native vs Box64 vs Box86 selection
  drivers.sh             GPU + DirectX driver selection
  package-manager.sh     secure package sync & integrity checks
  config.sh              settings load / validate / migrate
  menu.sh                interactive TUI
  winux-launcher.sh      the `winux` command
config/defaults.conf     documented default settings
tests/run-tests.sh       regression suite (42 checks)
patches/                 upstream Wine/Box64 patches (Termux portability)
components/              Termux-X11, Input Bridge, liblzma
```

---

## Security fixes over upstream

The upstream `package-manager` executed `rm -rf "$PREFIX/$i"` on lines read
straight from a downloaded manifest with **no validation** — a tampered
manifest could delete arbitrary files via `../` or absolute paths.

Winux validates every manifest path (`pm_safe_path` / `pm_resolve_inside`):
absolute paths, `..` components and anything escaping the prefix are refused.
Verified by the test suite (8 malicious paths blocked, 5 legitimate allowed).

Other fixes:

- bounded download retries (upstream used `--tries=0`, which hung forever)
- dependency and download errors are reported instead of hidden behind `&>/dev/null`
- no infinite loops (upstream's storage-permission loop had no exit)
- settings are schema-validated before being written

---

## Tests

```bash
bash tests/run-tests.sh
```

42 checks covering syntax, architecture mapping, manifest path security,
config validation, engine selection, driver selection and launcher/menu
smoke tests. `shellcheck -S warning` passes with zero warnings.

---

## Credits

- **[olegos2/mobox](https://github.com/olegos2/mobox)** — original project
  (archived June 2025). Note: upstream ships **no license**, so this fork
  inherits that status; treat it accordingly.
- [Box64](https://github.com/ptitSeb/box64) / [Box86](https://github.com/ptitSeb/box86)
  — CPU translation
- [Wine](https://www.winehq.org/) — Windows compatibility layer
- [DXVK](https://github.com/doitsujin/dxvk) · [VKD3D-Proton](https://github.com/HansKristian-Work/vkd3d-proton)
  — DirectX → Vulkan
- [Turnip](https://docs.mesa3d.org/drivers/turnip.html) / Mesa — GPU drivers
