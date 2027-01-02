# Changelog — AntiGem Smooth

## v1.5.0 (2027-01-02)
- **Chạy lệnh nhanh hơn khi rời AntiGem** (mới, có công tắc, mặc định bật): sang app khác hoặc tắt màn hình thì lệnh nặng chạy ở mức Build mượt, mở lại AntiGem thì về chế độ đang chọn. Trước đây chế độ Siêu mát kìm lệnh cả khi không ai nhìn vào AntiGem. Build một app nhỏ trên V2352A: 17 giây còn 9–11 giây.
- **Quay lại AntiGem là mượt ngay**: phần tăng tốc màn hình được giữ thêm 10 phút sau khi rời app. Bản 1.4.0 tắt ngay khi rời app, nên mỗi lần quay lại có tới 3 giây chưa được tăng tốc.

## v1.4.0 (2027-01-01)
- **Tăng tốc màn hình khi dùng AntiGem** (mới, có công tắc): tự chạy khi AntiGem hiện trên màn hình và trả lại như cũ khi rời app. Giữ GPU không ngủ giữa hai lần chữ hiện ra, và cho luồng vẽ của AntiGem một mức xung tối thiểu. Đo trong app AntiGem thật trên V2352A: khung hình trễ từ 21–75% xuống 0%, khi có lệnh nặng chạy kèm thì từ 18% xuống 0%.
- **Chữ của AI ra đều hơn lúc đang build**: cầu nối và các agent chạy thoáng ở mọi chế độ, chỉ lệnh nặng bị giới hạn. Với chương trình giả lập, độ trễ của chữ ở những lần chậm giảm khoảng một nửa.
- **Bỏ giới hạn nhiệt**: bỏ công tắc "Bảo vệ nhiệt tự động", ba thanh ngưỡng nhiệt và việc tự ép lệnh xuống nhân nhỏ khi máy nóng. Nhiệt độ chỉ còn hiện để xem.
- **Mô tả chế độ bằng số đo thật**: thời gian build gấp khoảng 1,5 / 2,2 / 3,3 lần so với không có module. Thanh "Xung tối đa" giờ áp dụng đúng giá trị đã chọn cho lệnh nặng.
- Đổi tên hiển thị thành **AntiGem Smooth**.

## v1.3.1 (2027-01-01)
- **Sửa dịch vụ nền ngừng làm việc sau khi rời app quản lý root**: dịch vụ bật từ WebUI nằm chung nhóm tiến trình với app SukiSU / KernelSU, nên Android đóng băng nó vài giây sau khi rời app và tắt hẳn khi vuốt tắt app. Giờ dịch vụ tự chuyển ra ngoài. Dịch vụ được bật lúc khởi động máy không bị lỗi này.

## v1.3.0 (2027-01-01)
- **Dịch vụ nền nhẹ hơn hẳn**: từ 58–72% xuống 1–3% một nhân nhỏ (đo trên V2352A). Bản cũ tạo khoảng 300 tiến trình con mỗi vòng; bản mới chỉ xem tiến trình mới sinh ra trong nhóm của module.
- **Xếp nhóm nhanh hơn**: lệnh nặng mới được chuyển nhóm trong khoảng 3 giây, trước đây là 6-16 giây và có lúc hơn 20 giây.
- **Hết nhảy qua lại giữa "nóng" và "ấm"**: dùng nhiệt CPU trung bình, hạ từng mức một và giữ mỗi mức ít nhất 30 giây. Riêng nhiệt CPU chỉ đưa lên mức "ấm", trừ khi trung bình vượt ngưỡng 15°C.
- **Dọn Gradle an toàn**: không dừng bản build đang chạy, hiện đúng dung lượng đang giữ (RAM + swap). Tự dọn giờ tính theo thời gian không build thay vì theo RAM trống.
- **WebUI**: làm mới nhanh hơn (5,4 giây xuống 0,8 giây), tắt sẵn mục mà kernel không hỗ trợ, báo khi dịch vụ nền không chạy, báo lỗi khi cài đặt bị từ chối, lọc tên tiến trình trước khi hiển thị, hiện đủ nhiệt độ CPU và dung lượng RAM (trước đây bị cắt chữ).
- **Bỏ phần không có tác dụng**: chỉnh `nice`/`ionice` cho từng luồng khi máy có nhóm CPU (bản cũ còn vô tình nâng ưu tiên của lệnh đã tự hạ), công tắc "Khiên bảo vệ app ai.antigem" và việc xóa bộ nhớ đệm khi dọn Gradle.
- **Sửa nhỏ**: dò lại cảm biến nhiệt mỗi lần khởi động thay vì dùng số thứ tự đã lưu; sau khi khởi động mềm luôn thay dịch vụ nền cũ bằng bản vừa cài; tắt module không còn đổi mức ưu tiên (`nice`) mà lệnh tự đặt.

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
