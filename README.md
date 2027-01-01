<div align="center">
  <img src="assets/banner.svg" alt="AntiGem Smooth & Cool Guard v1.2.0 Banner" width="100%" />

  <br/><br/>

  [![Release](https://img.shields.io/github/v/release/huyzxr/AntiGem-Smooth?style=for-the-badge&color=007aff&label=Phiên%20bản)](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)
  [![Downloads](https://img.shields.io/github/downloads/huyzxr/AntiGem-Smooth/total?style=for-the-badge&color=34c759&label=Lượt%20tải)](https://github.com/huyzxr/AntiGem-Smooth/releases)
  [![WebUI](https://img.shields.io/badge/WebUI-iOS%20Liquid%20Glass-5856d6?style=for-the-badge)](https://huyzxr.github.io/AntiGem-Smooth/)
  [![Root](https://img.shields.io/badge/SukiSU%20Nova%20%7C%20KSU%20%7C%20Magisk-af52de?style=for-the-badge&logo=android&logoColor=white)](#cài-đặt)
  [![License](https://img.shields.io/badge/License-MIT-636366?style=for-the-badge)](LICENSE)

  <br/>

  **🇻🇳 Tiếng Việt** · **[🇺🇸 English](README_EN.md)**

  <br/>

  **[🌐 Trang Giới Thiệu & Demo WebUI Trực Tiếp](https://huyzxr.github.io/AntiGem-Smooth/)** ·
  **[⬇️ Tải Module (.zip) v1.2.0](https://github.com/huyzxr/AntiGem-Smooth/releases/download/v1.2.0/AntiGem_Smooth_v1.2.0_huyzxr.zip)** ·
  **[📜 Changelog](CHANGELOG.md)**

</div>

---

## Giới thiệu

**AntiGem Smooth & Cool Guard** là module root systemless dành cho **SukiSU Nova / SukiSU Ultra / KernelSU / KernelSU Next / APatch / Magisk**, thiết kế chuyên biệt để **giảm giật lag giao diện và hạ nhiệt độ máy** mỗi khi chạy **AntiGem** (Ubuntu Linux chroot, `agy`, `claude`, `opencode`, `codex`, `Gradle`, `Node.js`, `Python`, `Git`…) trên điện thoại Android.

Module đi kèm **WebUI phong cách iOS Liquid Glass (Auto / Light / Dark, Tiếng Việt / English)** cho phép đổi chế độ tức thì không cần khởi động lại máy, giám sát sơ đồ nhân CPU, nhiệt độ và danh sách tiến trình AntiGem theo thời gian thực.

---

## Vì sao chạy AntiGem gây lag & nóng máy bất thường?

Trên Android, mọi tiến trình Linux chroot do AntiGem khởi chạy mặc định kế thừa thẳng **cgroup của ứng dụng tiền cảnh (`top-app`)** — kể cả khi bạn đã chuyển sang app khác:

| Vấn đề đo thực tế trên Android | Hậu quả trực tiếp |
| :--- | :--- |
| **`cpuset:/top-app` (`cpu0–7`)** | Chroot chạy tràn lên cả nhân **Prime (Cortex-X4)** và toàn bộ nhân **Big**, tranh CPU trực tiếp với `SurfaceFlinger`, `SystemUI`, `Launcher` và app `ai.antigem`. |
| **`cpu:/top-app` (WALT / `uclamp` boost)** | Mọi lệnh shell/CLI ngắn đều kích xung nhân Big/Prime lên kịch trần (`2.8–3.0 GHz`) → nóng máy nhanh → dính thermal throttling bóp xung toàn hệ thống. |
| **`blkio:/top` + `nice 0`** | `rg`, `git`, `npm`, `gradle`, `aapt2`, `zip` tranh hàng đợi đọc/ghi UFS ngang hàng với giao diện Android → khựng cảm ứng & bàn phím. |
| **`GradleDaemon` treo nền** | Giữ heap `2–3 GB`, gây áp lực nén/xả zRAM (`kswapd0`) và ngốn CPU âm ỉ. |

---

## Kiến trúc cách ly 3 tầng (3-Tier Isolation)

<div align="center">
  <img src="assets/architecture.svg" alt="Kiến trúc cách ly Cgroup 3 tầng" width="100%" />
</div>

1. **Tầng 0 — Bảo vệ tuyệt đối giao diện Android (`ai.antigem`, `SurfaceFlinger`, `SystemUI`, `Launcher`)**:
   - Giữ nguyên `top-app` và **dành riêng nhân Prime + nhân Big** (`cpu6–7` ở chế độ *Cân bằng*, `cpu5–7` ở *Siêu mát*) để giao diện luôn mượt 120Hz.
2. **Tầng 1 — Core Chroot (`antigem_bg`)**:
   - Áp dụng cho `agy_ide_bridge`, `agy`, `claude`, `opencode`, `codex`, `su`.
   - Tắt `uclamp.min` boost, tách khỏi nhân Prime, giữ `nice +6` chính xác để luồng phản hồi chat vẫn mượt mà không làm nóng máy.
3. **Tầng 2 — Heavy Workers (`antigem_heavy` + `blkio/background`)**:
   - Áp dụng cho `java`/`GradleDaemon`, `javac`, `kotlinc`, `node`, `python`, `clang`, `cargo`, `aapt2`, `d8`, `rg`, `git`, `zip`, `bash`…
   - Giới hạn nhân hẹp hơn, đặt trần `uclamp.max`, giới hạn băng thông `CFS Quota`, `nice +12`, `ionice idle` và `blkio/background`. Nhờ cơ chế kế thừa cgroup của Linux, **mọi lệnh con đều được cách ly ngay từ lúc `fork()`**.

---

## So sánh 4 chế độ vận hành (đổi trực tiếp trên WebUI)

| Thông số *(ví dụ máy 8 nhân 3+4+1)* | Siêu mát (`cool`) | Cân bằng (`balanced`) *(Mặc định)* | Build mượt (`smooth_build`) | Mặc định gốc (`stock`) |
| :--- | :---: | :---: | :---: | :---: |
| **Nhân dành riêng cho UI Android** | `CPU 5–7` *(2 Big + Prime)* | `CPU 6–7` *(1 Big + Prime)* | `CPU 7` *(Prime)* | Không tách |
| **CPU cho Core Chroot (`antigem_bg`)** | `CPU 0–4` | `CPU 0–5` | `CPU 0–6` | `CPU 0–7` |
| **CPU cho Heavy Workers (`antigem_heavy`)** | `CPU 0–3` | `CPU 0–4` | `CPU 0–5` | `CPU 0–7` |
| **Trần xung `uclamp.max` (Core / Heavy)** | `50% / 38%` | `68% / 52%` | `84% / 70%` | `100%` |
| **Băng thông CPU (`CFS Quota`)** | `260% / 180%` | `380% / 260%` | `540% / 400%` | Không giới hạn |
| **Độ ưu tiên `nice` chính xác** | `+8 / +14` | `+6 / +12` | `+4 / +10` | `0` |
| **Cách ly I/O (`blkio` + `ionice`)** | Nền (`idle`) | Nền (`idle`) | Nền (`idle`) | Mặc định |

> Module **tự nhận diện kiến trúc nhân CPU (Little / Mid / Prime)** trên mọi máy Android (Snapdragon, Dimensity, Exynos, Tensor…) và kích hoạt **Bảo vệ nhiệt tự động (Thermal Guard)** có hysteresis khi Pin ≥ `40°C`, Vỏ ≥ `45°C` hoặc CPU ≥ `76°C`.

---

## Tính năng nổi bật

- **Tương thích rộng**: Hỗ trợ **SukiSU Nova**, SukiSU Ultra, KernelSU, KernelSU Next, APatch và Magisk (systemless với `skip_mount`).
- **Tối ưu riêng cho SukiSU Nova WebUI**: Cơ chế tự gửi lại `readEngine()` chống rơi lệnh lúc mở trang, mở được WebUI ngay cả trước khi khởi động lại (`/data/adb/modules_update/`), gom `bundle` 1 lượt phản hồi cực nhanh.
- **Đặt `nice` chính xác 100%**: Tự kiểm nghiệm `toybox renice` (cộng dồn) vs `busybox renice` (tuyệt đối) nên không bao giờ bị ép nhầm xuống `nice=19` và khôi phục đúng `nice=0` khi tắt.
- **Dọn `GradleDaemon` treo 1 chạm**: Nút bấm ngay trên WebUI (kèm tùy chọn tự dọn khi RAM khả dụng < 25%) giúp giải phóng nhanh RAM/zRAM.
- **Daemon siêu nhẹ tự cách ly**: Chính tiến trình giám sát tự đưa mình vào `background` cgroup (`nice +15`, `ionice idle`), ngủ thích ứng `3s / 8s / 12s` theo trạng thái màn hình và hoạt động của AntiGem.
- **Cập nhật OTA tự động (`updateJson`)** & **gỡ cài đặt sạch 100%** (tự dừng daemon, trả tiến trình về mặc định gốc và xóa toàn bộ cgroup tạm).

---

## Cài đặt

1. Tải bản phát hành mới nhất tại **[GitHub Releases](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)** (`AntiGem_Smooth_v1.2.0_huyzxr.zip`).
2. Mở **SukiSU Nova / KernelSU / APatch / Magisk Manager** → **Modules** → **Install from storage** → chọn file `.zip`.
3. **Khởi động lại máy** (hoặc bấm nút **Action** / mở **WebUI** để kích hoạt và tinh chỉnh ngay).

> **Mẹo sử dụng**: Nếu cuộc trò chuyện trong app AntiGem đã quá dài gây lag khi cuộn WebView, hãy dùng lệnh `/compact` hoặc mở đoạn chat mới để giảm tải render cho chính giao diện app Android.

---

## Tự build từ mã nguồn

```sh
git clone https://github.com/huyzxr/AntiGem-Smooth.git
cd AntiGem-Smooth
sh build.sh
```

File ZIP đầu ra sẽ nằm tại `dist/AntiGem_Smooth_v<version>_huyzxr.zip` (tự động kiểm tra cú pháp POSIX `sh`/`dash`, kiểm tra JS WebUI bằng `node --check` và đồng bộ `docs/webui-preview.html`).

---

## Tác giả & Mã nguồn mở

<div align="center">
  <a href="https://github.com/huyzxr">
    <img src="https://avatars.githubusercontent.com/huyzxr?s=160" width="84" height="84" alt="@huyzxr avatar" style="border-radius: 50%;" />
  </a>
  <br/>
  <strong>Huy (<a href="https://github.com/huyzxr">@huyzxr</a>)</strong>
  <br/>
  <sub>Phát hành theo giấy phép <a href="LICENSE">MIT License</a> · Mở Issue hoặc Pull Request nếu bạn muốn đóng góp!</sub>
</div>
