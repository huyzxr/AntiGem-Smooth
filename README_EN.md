<div align="center">
  <img src="assets/banner.svg" alt="AntiGem Smooth & Cool Guard v1.2.0 Banner" width="100%" />

  <br/><br/>

  [![Release](https://img.shields.io/github/v/release/huyzxr/AntiGem-Smooth?style=for-the-badge&color=007aff&label=Release)](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)
  [![Downloads](https://img.shields.io/github/downloads/huyzxr/AntiGem-Smooth/total?style=for-the-badge&color=34c759&label=Downloads)](https://github.com/huyzxr/AntiGem-Smooth/releases)
  [![WebUI](https://img.shields.io/badge/WebUI-iOS%20Liquid%20Glass-5856d6?style=for-the-badge)](https://huyzxr.github.io/AntiGem-Smooth/)
  [![Root](https://img.shields.io/badge/SukiSU%20Nova%20%7C%20KSU%20%7C%20Magisk-af52de?style=for-the-badge&logo=android&logoColor=white)](#installation)
  [![License](https://img.shields.io/badge/License-MIT-636366?style=for-the-badge)](LICENSE)

  <br/>

  **[🇻🇳 Tiếng Việt](README.md)** · **🇺🇸 English**

  <br/>

  **[🌐 Showcase & Live Interactive WebUI Demo](https://huyzxr.github.io/AntiGem-Smooth/)** ·
  **[⬇️ Download ZIP v1.2.0](https://github.com/huyzxr/AntiGem-Smooth/releases/download/v1.2.0/AntiGem_Smooth_v1.2.0_huyzxr.zip)** ·
  **[📜 Changelog](CHANGELOG.md)**

</div>

---

## Overview

**AntiGem Smooth & Cool Guard** is a systemless root module for **SukiSU Nova / SukiSU Ultra / KernelSU / KernelSU Next / APatch / Magisk** engineered to eliminate UI stutter and overheating while running **AntiGem** (Ubuntu Linux chroot, `agy`, `claude`, `opencode`, `codex`, `Gradle`, `Node.js`, `Python`, `Git`, etc.) on Android phones.

It ships with an offline **iOS Liquid Glass WebUI** (Auto / Light / Dark, Vietnamese & English) for live profile switching without rebooting, real-time CPU core allocation visualization, thermal monitoring, and live AntiGem process inspection.

---

## Why Does AntiGem Cause Lag & Overheating?

On Android, Linux chroot processes launched by AntiGem inherit the foreground app's **`top-app` cgroups** (`cpuset:/top-app`, `cpu:/top-app`, `blkio:/top`) — even after you switch to another app:

- **CPU Starvation**: Chroot CLI tools and builds run across all cores including the **Prime Cortex-X4** and **Big cores**, contending directly with `SurfaceFlinger`, `SystemUI`, `Launcher`, and the `ai.antigem` UI.
- **Unnecessary Frequency Boosts**: `cpu:/top-app` triggers WALT/`uclamp` boost, pegging Big/Prime cores to 2.8–3.0 GHz even for short shell commands, causing rapid thermal buildup and system-wide thermal throttling.
- **Storage I/O Contention**: Heavy disk scans (`rg`, `git`, `npm`, `gradle`, `aapt2`, `zip`) compete in `blkio:/top` with Android UI reads.
- **Idle Build Daemons**: Lingering `GradleDaemon` / `KotlinCompileDaemon` instances hold 2–3 GB heap and keep zRAM swapping (`kswapd0`) busy.

---

## 3-Tier Cgroup Isolation Architecture

<div align="center">
  <img src="assets/architecture.svg" alt="3-Tier Cgroup Isolation Architecture" width="100%" />
</div>

1. **Tier 0 — Protected Android UI (`ai.antigem`, `SurfaceFlinger`, `SystemUI`, `Launcher`)**:
   - Remains untouched in `top-app` with **exclusive Prime + Big core headroom** reserved solely for smooth 120Hz UI rendering.
2. **Tier 1 — Core Chroot (`antigem_bg`)**:
   - Covers `agy_ide_bridge`, `agy`, `claude`, `opencode`, `codex`, `su`.
   - Zero `uclamp.min` boost, excluded from Prime core, exact `nice +6` so chat streaming stays snappy without heating the SoC.
3. **Tier 2 — Heavy Workers (`antigem_heavy` + `blkio/background`)**:
   - Covers `java`/`GradleDaemon`, `javac`, `kotlinc`, `node`, `python`, `clang`, `cargo`, `aapt2`, `d8`, `rg`, `git`, `zip`, `bash`, etc.
   - Tighter CPU subset, lower `uclamp.max`, optional `CFS Quota`, exact `nice +12`, `ionice idle`, and `blkio/background`. Thanks to Linux cgroup inheritance, **every child process is isolated from microsecond zero at `fork()`**.

---

## Profiles Comparison

| Parameter *(8-core 3+4+1 example)* | Ultra Cool (`cool`) | Balanced (`balanced`) *(Default)* | Smooth Build (`smooth_build`) | Stock (`stock`) |
| :--- | :---: | :---: | :---: | :---: |
| **UI-Exclusive Cores** | `CPU 5–7` *(2 Big + Prime)* | `CPU 6–7` *(1 Big + Prime)* | `CPU 7` *(Prime)* | None |
| **Core Chroot (`antigem_bg`)** | `CPU 0–4` | `CPU 0–5` | `CPU 0–6` | `CPU 0–7` |
| **Heavy Workers (`antigem_heavy`)** | `CPU 0–3` | `CPU 0–4` | `CPU 0–5` | `CPU 0–7` |
| **`uclamp.max` Cap (Core / Heavy)** | `50% / 38%` | `68% / 52%` | `84% / 70%` | `100%` |
| **CPU Bandwidth (`CFS Quota`)** | `260% / 180%` | `380% / 260%` | `540% / 400%` | Unlimited |
| **Exact `nice` Priority** | `+8 / +14` | `+6 / +12` | `+4 / +10` | `0` |
| **Background I/O (`blkio` + `ionice`)** | Idle | Idle | Idle | Stock |

> Automatically detects Little / Mid / Prime CPU clusters on any Android SoC and activates **Thermal Guard** with hysteresis when Battery ≥ `40°C`, Shell ≥ `45°C`, or CPU ≥ `76°C`.

---

## Installation

1. Download the latest release ZIP from **[GitHub Releases](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)** (`AntiGem_Smooth_v1.2.0_huyzxr.zip`).
2. Flash in **SukiSU Nova / KernelSU / APatch / Magisk Manager**.
3. Reboot (or tap **Action** / open **WebUI** to activate immediately).
4. Uninstalling cleanly stops the watchdog, restores all AntiGem processes to stock cgroups & `nice 0`, and removes temporary cgroups.

---

## Author & License

<div align="center">
  <a href="https://github.com/huyzxr">
    <img src="https://avatars.githubusercontent.com/huyzxr?s=160" width="84" height="84" alt="@huyzxr avatar" style="border-radius: 50%;" />
  </a>
  <br/>
  <strong>Huy (<a href="https://github.com/huyzxr">@huyzxr</a>)</strong>
  <br/>
  <sub>Released under the <a href="LICENSE">MIT License</a>.</sub>
</div>
