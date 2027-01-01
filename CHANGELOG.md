# Changelog — AntiGem Smooth & Cool Guard

## v1.2.0 (2027-01-01)
- **Tác giả & Mã nguồn thời gian thực trong WebUI**: Đồng bộ tên hiển thị và ảnh đại diện trực tiếp từ GitHub (`@huyzxr`), kèm liên kết mở nhanh trang tác giả, kho mã nguồn và trang Releases ngay trong SukiSU Nova / KernelSU / Magisk WebUI.
- **Hỗ trợ cập nhật OTA (`updateJson`)**: Tích hợp `update.json` chuẩn Magisk / KernelSU / SukiSU Nova để nhận bản cập nhật trực tiếp từ GitHub Releases.
- **Trang giới thiệu GitHub Pages & Demo WebUI tương tác**: Có thể trải nghiệm trước giao diện iOS Liquid Glass trực tiếp trên trình duyệt tại `https://huyzxr.github.io/AntiGem-Smooth/`.

## v1.1.0 (2027-01-01)
- **Sửa lỗi `renice -n` cộng dồn trên Android Toybox**: Tự phát hiện chế độ tương đối/tuyệt đối (`detect_renice_mode`), đặt `nice` chính xác (`+6` / `+12`) cho từng luồng và trả đúng về `0` khi khôi phục gốc.
- **Cách ly chính daemon của module**: Đưa tiến trình watchdog vào `cpuset/cpu/blkio:/background`, `nice +15`, `ionice idle` để không bao giờ đứng trên nhân Prime/Big.
- **Sửa hoàn nguyên khi tắt `IO_ISOLATE` / `OOM_GUARD`**: Trả sạch `blkio`, `ionice` và `oom_score_adj` khi người dùng tắt công tắc.
- **Chống race condition & tự xóa cache nhiệt cũ**: Thêm khóa `mkdir` cho `apply_once`, ghi nguyên tử `.tmp → mv`, gắn phiên bản cache `THERM_MAP_VER=2` (ưu tiên `tz_shell`), nâng cấp tự động ngưỡng nhiệt `40°C / 45°C / 76°C` và dừng daemon cũ khi flash đè.
- **Tăng tốc `bundle` gấp ~2 lần**: Gom `status + procs` vào 1 lượt quét duy nhất, bổ sung thanh trượt ngưỡng nhiệt CPU (`55–90°C`) và hiển thị `nice` từng tiến trình trong WebUI.

## v1.0.1 (2027-01-01)
- **Sửa treo "Đang kết nối..." trên SukiSU Nova**: Tăng tốc quét tiến trình gấp ~10–35 lần bằng `list_candidate_pids()`, gom `bundle` 1 lệnh duy nhất, bổ sung cơ chế tự gửi lại `readEngine()` cho SukiSU Nova và hỗ trợ mở WebUI trước khi khởi động lại (`/data/adb/modules_update/`).

## v1.0.0 (2027-01-01)
- Phát hành đầu tiên: Cách ly cgroup 3 tầng (`cpuset`, `cpuctl`/`uclamp.max`, `CFS quota`, `blkio`, `nice`/`ionice`), tự nhận diện kiến trúc nhân CPU mọi máy Android, Bảo vệ nhiệt tự động (Thermal Guard), nút dọn `GradleDaemon` treo và WebUI iOS Liquid Glass (VI/EN, Auto/Light/Dark).
