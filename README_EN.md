<div align="center">
  <img src="assets/banner.svg" alt="AntiGem Smooth v1.5.0 Banner" width="100%" />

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
  **[⬇️ Download ZIP v1.5.0](https://github.com/huyzxr/AntiGem-Smooth/releases/download/v1.5.0/AntiGem_Smooth_v1.5.0_huyzxr.zip)** ·
  **[📜 Changelog](CHANGELOG.md)**

</div>

---

## Overview

**AntiGem Smooth** is a systemless root module for **SukiSU Nova / SukiSU Ultra / KernelSU / KernelSU Next / APatch / Magisk** that keeps **AntiGem** smooth while commands and builds run and while the AI is answering (Ubuntu Linux chroot, `agy`, `claude`, `opencode`, `codex`, `Gradle`, `Node.js`, `Python`, `Git`, etc.) on Android phones.

It ships with an offline **iOS Liquid Glass WebUI** (Auto / Light / Dark, Vietnamese & English) for live profile switching without rebooting, a live view of the CPU cores, temperatures and AntiGem processes.

---

## Why does AntiGem lag?

On Android, Linux chroot processes launched by AntiGem inherit the foreground app's **`top-app` cgroups** (`cpuset:/top-app`, `cpu:/top-app`, `blkio:/top`) — even after you switch to another app:

- **CPU Starvation**: Chroot CLI tools and builds run across all cores including the **Prime Cortex-X4** and **Big cores**, contending directly with `SurfaceFlinger`, `SystemUI`, `Launcher`, and the `ai.antigem` UI.
- **Unnecessary Frequency Boosts**: `cpu:/top-app` triggers WALT/`uclamp` boost, pegging Big/Prime cores to 2.8–3.0 GHz even for short shell commands, causing rapid thermal buildup and system-wide thermal throttling.
- **Many processes at once**: Builds, `rg`, `git`, `npm` and `gradle` share the CPU equally with the threads that draw the screen, so frames get lost.
- **Idle Build Daemons**: Lingering `GradleDaemon` / `KotlinCompileDaemon` instances hold 2–3 GB heap and keep zRAM swapping (`kswapd0`) busy.
- **The GPU falls asleep between two pieces of text**: AI text arrives about 10 times per second, but the GPU sleeps after `80 ms` without work and needs `10–17 ms` to wake up. About 30–47% of the updates after a pause had to wait for it and came late.
- **AntiGem's drawing threads run at low clocks**: each update is a tiny bit of work, so Android does not raise the clock when it is needed.

---

## 3-Tier Cgroup Isolation Architecture

<div align="center">
  <img src="assets/architecture.svg" alt="3-Tier Cgroup Isolation Architecture" width="100%" />
</div>

1. **Tier 0 — Protected Android UI (`ai.antigem`, `SurfaceFlinger`, `SystemUI`, `Launcher`)**:
   - Stays in `top-app`. **AntiGem's Linux processes never use the Prime core**, and heavy commands never use at least the 2 fastest cores.
   - While AntiGem is on screen, its drawing is sped up as well (see below).
2. **Tier 1 — Core Chroot (`antigem_bg`)**:
   - Covers `agy_ide_bridge`, `agy`, `claude`, `opencode`, `codex`, `su`.
   - AI text passes through here on its way to the screen and needs very little CPU, so it runs freely in every mode (`cpu0–6`, no clock limit).
3. **Tier 2 — Heavy Workers (`antigem_heavy`)**:
   - Covers `java`/`GradleDaemon`, `javac`, `kotlinc`, `node`, `python`, `clang`, `cargo`, `aapt2`, `d8`, `rg`, `git`, `zip`, `bash`, etc.
   - Tighter CPU subset, lower `uclamp.max` and a much smaller CPU share than the UI. Thanks to Linux cgroup inheritance, **every child process is born inside the module's group at `fork()`** and is moved to the heavy group within a few seconds.

---

## Profiles Comparison

| Parameter *(8-core 3+4+1 example)* | Ultra Cool (`cool`) | Balanced (`balanced`) *(Default)* | Smooth Build (`smooth_build`) | Stock (`stock`) |
| :--- | :---: | :---: | :---: | :---: |
| **Build time compared to no module** | about `3.3x` | about `2.2x` | about `1.5x` | `1x` |
| **CPU for heavy commands (`antigem_heavy`)** | `CPU 0–3` | `CPU 0–4` | `CPU 0–5` | `CPU 0–7` |
| **Clock limit for heavy commands (`uclamp.max`)** | `38%` | `52%` | `70%` | `100%` |
| **Cores without heavy commands** | `CPU 4–7` | `CPU 5–7` | `CPU 6–7` | None |
| **CPU for the bridge and agents (`antigem_bg`)** | `CPU 0–6` | `CPU 0–6` | `CPU 0–6` | `CPU 0–7` |
| **CPU bandwidth of heavy commands (`CFS Quota`)** ¹ | `180%` | `260%` | `400%` | Unlimited |
| **Background I/O (`blkio`)** ² | Background | Background | Background | Stock |

¹ Only works if the kernel has `CONFIG_CFS_BANDWIDTH`. ² Only works with the BFQ I/O scheduler. The WebUI turns off what the device does not support (the vivo V2352A supports neither).

> The first three modes kept the screen equally smooth in the measurements; they differ in build time and heat. The module detects the CPU cores on any Android SoC.

---

## Screen boost while using AntiGem

It has its own switch in the WebUI and is on by default. The service notices that AntiGem is on screen (within about 3 seconds) and then:

1. **Keeps the GPU from sleeping between two pieces of text**: the delay before it sleeps goes from `80` to `300 ms` (Adreno GPUs).
2. **Gives AntiGem's drawing threads a minimum clock** (`uclamp.min` 512/1024 for the main thread and the `RenderThread`s). It only has an effect while something is being drawn.

Both are undone 10 minutes after you leave AntiGem, or when you turn the switch off, choose *Stock* or uninstall. They stay for those 10 minutes so that AntiGem is smooth at once when you come back. The battery current was about 0–30 mA higher on a level of 380 mA, which is about the size of the measuring error.

---

## Faster commands while you are away

It has its own switch in the WebUI and is on by default. When you switch to another app or turn the screen off, heavy commands run at the *Smooth Build* level. Back in AntiGem they return to the level of the chosen mode within about 3 seconds.

Measured on the vivo V2352A:

| | Ultra Cool | Level while away | No module |
| :--- | :---: | :---: | :---: |
| Building a small real app | 17 s | 9–11 s | 7.5 s |
| Opening another app while a heavy command runs ¹ | 362 ms | 377 ms | not measured |

¹ Without any command running: 317 ms. Average of 4 launches.

---

## Measured (vivo V2352A, 8 cores)

**In the real AntiGem app** (144 Hz screen, a command running and text appearing, switched on and off in turns):

| | Boost off | Boost on |
| :--- | :---: | :---: |
| Late frames | 21–75% | 0% |
| 95% of frames done within | 19–30 ms | 9–10 ms |
| Late frames with a heavy command running | 18% | 0% |
| 95% of frames done within, with a heavy command running | 13.4 ms | 5.5 ms |

**A program that draws like an app at 120 frames per second**, next to a load shaped like an APK build (computing, memory, disk reads, many child processes):

| | Without module | With module |
| :--- | :---: | :---: |
| Frames shown per second | 54–65 | 117–120 |
| Frames lost | 46–55% | 0–2% |

The price is that **heavy commands run slower**, because they have to give way (see the table of modes). For the fastest builds while you are not using the phone, choose *Stock*. Temperatures are only shown: since 1.4.0 the module no longer limits anything by temperature, the phone's own protection takes care of that.

---

## Installation

1. Download the latest release ZIP from **[GitHub Releases](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)** (`AntiGem_Smooth_v1.5.0_huyzxr.zip`).
2. Flash in **SukiSU Nova / KernelSU / APatch / Magisk Manager**.
3. Reboot (or tap **Action** / open **WebUI** to activate immediately).
4. Uninstalling stops the daemon, returns all AntiGem processes to their stock groups and removes the temporary cgroups.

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
