<div align="center">
  <img src="assets/banner.svg" alt="AntiGem Smooth v1.5.0 Banner" width="100%" />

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
  **[⬇️ Tải Module (.zip) v1.5.0](https://github.com/huyzxr/AntiGem-Smooth/releases/download/v1.5.0/AntiGem_Smooth_v1.5.0_huyzxr.zip)** ·
  **[📜 Changelog](CHANGELOG.md)**

</div>

---

## Giới thiệu

**AntiGem Smooth** là module root systemless dành cho **SukiSU Nova / SukiSU Ultra / KernelSU / KernelSU Next / APatch / Magisk**, thiết kế chuyên biệt để **giữ AntiGem mượt lúc chạy lệnh, build và khi AI đang trả lời**, dành cho **AntiGem** (Ubuntu Linux chroot, `agy`, `claude`, `opencode`, `codex`, `Gradle`, `Node.js`, `Python`, `Git`…) trên điện thoại Android.

Module đi kèm **WebUI phong cách iOS Liquid Glass (Auto / Light / Dark, Tiếng Việt / English)** cho phép đổi chế độ tức thì không cần khởi động lại máy, xem sơ đồ nhân CPU, nhiệt độ và danh sách tiến trình AntiGem theo thời gian thực.

---

## Vì sao dùng AntiGem bị lag?

Trên Android, mọi tiến trình Linux chroot do AntiGem khởi chạy mặc định kế thừa thẳng **cgroup của ứng dụng tiền cảnh (`top-app`)** — kể cả khi bạn đã chuyển sang app khác:

| Vấn đề đo thực tế trên Android | Hậu quả trực tiếp |
| :--- | :--- |
| **`cpuset:/top-app` (`cpu0–7`)** | Chroot chạy tràn lên cả nhân **Prime (Cortex-X4)** và toàn bộ nhân **Big**, tranh CPU trực tiếp với `SurfaceFlinger`, `SystemUI`, `Launcher` và app `ai.antigem`. |
| **`cpu:/top-app` (WALT / `uclamp` boost)** | Mọi lệnh shell/CLI ngắn đều kích xung nhân Big/Prime lên kịch trần (`2.8–3.0 GHz`) → nóng máy nhanh → dính thermal throttling bóp xung toàn hệ thống. |
| **Lệnh nặng chạy nhiều tiến trình cùng lúc** | Build, `rg`, `git`, `npm`, `gradle` chia đều CPU với luồng vẽ màn hình → mất khung hình. |
| **`GradleDaemon` treo nền** | Giữ heap `2–3 GB`, gây áp lực nén/xả zRAM (`kswapd0`) và ngốn CPU âm ỉ. |
| **GPU ngủ giữa hai lần chữ hiện ra** | Chữ của AI ra khoảng 10 lần mỗi giây, còn GPU ngủ sau `80 ms` không có việc và mất `10–17 ms` để thức dậy → khoảng 30–47% số lần chữ ra sau một quãng nghỉ phải chờ GPU, nên bị trễ khung hình. |
| **Luồng vẽ của AntiGem chạy ở xung thấp** | Mỗi lần chỉ có chút việc nên Android không tăng xung → vẽ chậm đúng lúc cần nhanh. |

---

## Kiến trúc cách ly 3 tầng (3-Tier Isolation)

<div align="center">
  <img src="assets/architecture.svg" alt="Kiến trúc cách ly Cgroup 3 tầng" width="100%" />
</div>

1. **Tầng 0 — Bảo vệ tuyệt đối giao diện Android (`ai.antigem`, `SurfaceFlinger`, `SystemUI`, `Launcher`)**:
   - Giữ nguyên `top-app`, **nhân Prime không bao giờ bị tiến trình Linux của AntiGem dùng**, và lệnh nặng không được dùng ít nhất 2 nhân mạnh nhất.
   - Khi AntiGem ở trên màn hình thì phần vẽ được tăng tốc thêm (xem bên dưới).
2. **Tầng 1 — Core Chroot (`antigem_bg`)**:
   - Áp dụng cho `agy_ide_bridge`, `agy`, `claude`, `opencode`, `codex`, `su`.
   - Chữ của AI đi qua đây để lên màn hình mà lại dùng rất ít CPU, nên chế độ nào cũng chạy thoáng (`cpu0–6`, không giới hạn xung).
3. **Tầng 2 — Heavy Workers (`antigem_heavy`)**:
   - Áp dụng cho `java`/`GradleDaemon`, `javac`, `kotlinc`, `node`, `python`, `clang`, `cargo`, `aapt2`, `d8`, `rg`, `git`, `zip`, `bash`…
   - Giới hạn nhân hẹp hơn, đặt trần `uclamp.max` và phần chia CPU (`cpu.shares`) thấp hơn nhiều so với giao diện. Nhờ cơ chế kế thừa cgroup của Linux, **mọi lệnh con nằm trong nhóm của module ngay từ lúc `fork()`**, rồi được chuyển sang nhóm nặng trong vòng vài giây.

---

## So sánh 4 chế độ vận hành (đổi trực tiếp trên WebUI)

| Thông số *(ví dụ máy 8 nhân 3+4+1)* | Siêu mát (`cool`) | Cân bằng (`balanced`) *(Mặc định)* | Build mượt (`smooth_build`) | Mặc định gốc (`stock`) |
| :--- | :---: | :---: | :---: | :---: |
| **Thời gian build so với không có module** | khoảng `3,3` lần | khoảng `2,2` lần | khoảng `1,5` lần | `1` |
| **CPU cho lệnh nặng (`antigem_heavy`)** | `CPU 0–3` | `CPU 0–4` | `CPU 0–5` | `CPU 0–7` |
| **Trần xung của lệnh nặng (`uclamp.max`)** | `38%` | `52%` | `70%` | `100%` |
| **Nhân không có lệnh nặng** | `CPU 4–7` | `CPU 5–7` | `CPU 6–7` | Không có |
| **CPU cho cầu nối và agent (`antigem_bg`)** | `CPU 0–6` | `CPU 0–6` | `CPU 0–6` | `CPU 0–7` |
| **Băng thông CPU của lệnh nặng (`CFS Quota`)** ¹ | `180%` | `260%` | `400%` | Không giới hạn |
| **Cách ly I/O (`blkio`)** ² | Nền | Nền | Nền | Mặc định |

¹ Chỉ có tác dụng nếu kernel bật `CONFIG_CFS_BANDWIDTH`. ² Chỉ có tác dụng nếu kernel dùng bộ lập lịch I/O BFQ. WebUI tự tắt mục mà máy không hỗ trợ (vivo V2352A không hỗ trợ cả hai).

> Ba chế độ đầu giữ màn hình mượt như nhau trong các lần đo; khác nhau ở thời gian build và độ nóng của máy. Module **tự nhận diện các nhân CPU** trên mọi máy Android (Snapdragon, Dimensity, Exynos, Tensor…).

---

## Tăng tốc màn hình khi dùng AntiGem

Có công tắc riêng trên WebUI, mặc định bật. Dịch vụ nền tự nhận ra AntiGem đang ở trên màn hình (trong khoảng 3 giây) rồi:

1. **Giữ GPU không ngủ giữa hai lần chữ hiện ra**: thời gian chờ trước khi GPU ngủ tăng từ `80` lên `300 ms` (máy dùng GPU Adreno).
2. **Cho luồng vẽ của AntiGem một mức xung tối thiểu** (`uclamp.min` 512/1024 cho luồng chính và các `RenderThread`). Chỉ có tác dụng trong lúc đang vẽ.

Rời AntiGem quá 10 phút, tắt công tắc, chọn *Mặc định gốc* hoặc gỡ module thì cả hai được trả về như cũ. Giữ thêm 10 phút để lúc quay lại AntiGem là mượt ngay. Dòng tiêu thụ của pin khi bật cao hơn khoảng 0–30 mA trên mức 380 mA, bằng cỡ sai số đo.

---

## Chạy lệnh nhanh hơn khi rời AntiGem

Có công tắc riêng trên WebUI, mặc định bật. Khi bạn sang app khác hoặc tắt màn hình, lệnh nặng được chạy ở mức *Build mượt*. Mở lại AntiGem thì trong khoảng 3 giây lệnh về mức của chế độ đang chọn.

Đo trên vivo V2352A:

| | Siêu mát | Mức khi rời app | Không có module |
| :--- | :---: | :---: | :---: |
| Build một app nhỏ thật | 17 giây | 9–11 giây | 7,5 giây |
| Mở một app khác khi có lệnh nặng chạy ngầm ¹ | 362 ms | 377 ms | không đo |

¹ Khi không có lệnh nào chạy: 317 ms. Trung bình của 4 lần mở.

---

## Đo thực tế (vivo V2352A, 8 nhân)

**Trong app AntiGem thật** (màn hình 144 Hz, lúc đang chạy lệnh và chữ đang ra, bật tắt xen kẽ nhiều vòng):

| | Tăng tốc tắt | Tăng tốc bật |
| :--- | :---: | :---: |
| Khung hình trễ | 21–75% | 0% |
| 95% khung hình xong trong | 19–30 ms | 9–10 ms |
| Khung hình trễ, có lệnh nặng chạy kèm | 18% | 0% |
| 95% khung hình xong trong, có lệnh nặng chạy kèm | 13,4 ms | 5,5 ms |

**Chương trình giả lập app vẽ 120 khung hình/giây**, chạy cùng một tải giống build APK (tính toán, bộ nhớ, đọc ghi, mở nhiều tiến trình con):

| | Không có module | Có module |
| :--- | :---: | :---: |
| Khung hình hiện được mỗi giây | 54–65 | 117–120 |
| Khung hình bị mất | 46–55% | 0–2% |

Đổi lại, **lệnh nặng chạy chậm hơn** vì phải nhường CPU (xem bảng chế độ). Nếu cần build nhanh nhất và không dùng máy, chọn *Mặc định gốc*.

---

## Tính năng nổi bật

- **Tương thích rộng**: Hỗ trợ **SukiSU Nova**, SukiSU Ultra, KernelSU, KernelSU Next, APatch và Magisk (systemless với `skip_mount`).
- **Tối ưu riêng cho SukiSU Nova WebUI**: Cơ chế tự gửi lại `readEngine()` chống rơi lệnh lúc mở trang, mở được WebUI ngay cả trước khi khởi động lại (`/data/adb/modules_update/`), gom `bundle` 1 lượt phản hồi cực nhanh.
- **Dọn Gradle rảnh 1 chạm**: Hiện đúng dung lượng daemon đang giữ (RAM + swap), chỉ dừng daemon rảnh và không đụng bản build đang chạy. Có thể bật tự dọn sau 10 phút không build.
- **Daemon nhẹ**: phần lặp lại chỉ dùng lệnh có sẵn của shell, chạy trong nhóm `background` và nghỉ lâu hơn khi tắt màn hình. Mức dùng CPU đo được trên V2352A: 1–3% một nhân nhỏ, so với 58–72% ở bản 1.2.0.
- **Nhiệt độ chỉ để xem**: từ bản 1.4.0 module không còn tự giới hạn theo nhiệt. Việc chống quá nhiệt do hệ thống của máy lo.
- **Cập nhật OTA tự động (`updateJson`)** & **gỡ cài đặt sạch 100%** (tự dừng daemon, trả tiến trình về mặc định gốc và xóa toàn bộ cgroup tạm).

---

## Cài đặt

1. Tải bản phát hành mới nhất tại **[GitHub Releases](https://github.com/huyzxr/AntiGem-Smooth/releases/latest)** (`AntiGem_Smooth_v1.5.0_huyzxr.zip`).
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
