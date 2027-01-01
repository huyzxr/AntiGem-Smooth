#!/system/bin/sh
# customize.sh — Trình cài đặt AntiGem Smooth (@huyzxr)

VER="$(grep '^version=' "$MODPATH/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2)"

_loc="$(getprop persist.sys.locale 2>/dev/null)"
[ -z "$_loc" ] && _loc="$(getprop persist.sys.language 2>/dev/null)"
[ -z "$_loc" ] && _loc="$(getprop ro.product.locale 2>/dev/null)"
case "$_loc" in
  vi*|VI*) UI_LANG="vi" ;;
  *) UI_LANG="en" ;;
esac

t() {
  if [ "$UI_LANG" = "vi" ]; then
    printf '%s' "$1"
  else
    printf '%s' "$2"
  fi
}

ui_print "================================================"
ui_print "  AntiGem Smooth v$VER"
ui_print "  Author: @huyzxr · github.com/huyzxr/AntiGem-Smooth"
ui_print "  SukiSU Nova · KernelSU · APatch · Magisk"
ui_print "================================================"

MODEL="$(getprop ro.product.model 2>/dev/null)"
BRAND="$(getprop ro.product.brand 2>/dev/null)"
ANDROID_VER="$(getprop ro.build.version.release 2>/dev/null)"
KERNEL_VER="$(uname -r 2>/dev/null)"
SOC_MACHINE="$(cat /sys/devices/soc0/machine 2>/dev/null || getprop ro.soc.model 2>/dev/null)"

CPU_COUNT=0
for _c in /sys/devices/system/cpu/cpu[0-9]*; do
  [ -d "$_c" ] || continue
  CPU_COUNT=$((CPU_COUNT + 1))
done

MEM_TOTAL_KB=0
while IFS=': ' read -r k v _; do
  if [ "$k" = "MemTotal" ]; then
    MEM_TOTAL_KB="$v"
    break
  fi
done < /proc/meminfo 2>/dev/null

ui_print "- $(t 'Thiết bị' 'Device'): ${BRAND:-Android} ${MODEL:-unknown} (Android ${ANDROID_VER:-?})"
[ -n "$SOC_MACHINE" ] && ui_print "- SoC: $SOC_MACHINE ($CPU_COUNT CPU)"
ui_print "- Kernel: ${KERNEL_VER:-unknown} · RAM: $((MEM_TOTAL_KB / 1024)) MB"

if [ -d /data/local/antigem ]; then
  ui_print "- $(t 'Đã phát hiện môi trường AntiGem' 'Detected AntiGem chroot'): /data/local/antigem"
else
  ui_print "- $(t 'Chưa thấy /data/local/antigem (sẽ tự nhận khi AntiGem chạy)' '/data/local/antigem not found yet (auto-detects when AntiGem runs)')"
fi

set_perm_recursive "$MODPATH/bin" 0 0 0755 0755
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755

DATA_DIR="/data/adb/antigem_smooth"
CFG="$DATA_DIR/config.conf"
mkdir -p "$DATA_DIR" 2>/dev/null

# Dừng daemon cũ (nếu đang nâng cấp đè bản cũ) & xóa cache cũ
if [ -f "$DATA_DIR/daemon.pid" ]; then
  _old_pid="$(tr -d ' \n\r' < "$DATA_DIR/daemon.pid" 2>/dev/null)"
  case "$_old_pid" in
    ''|*[!0-9]*) ;;
    *)
      case "$(tr '\0' ' ' < "/proc/$_old_pid/cmdline" 2>/dev/null)" in
        *antigemsmooth*)
          kill "$_old_pid" 2>/dev/null
          sleep 1
          kill -9 "$_old_pid" 2>/dev/null
          ui_print "- $(t 'Đã dừng daemon bản cũ để nâng cấp sạch' 'Stopped previous daemon for clean upgrade')"
          ;;
      esac
      ;;
  esac
  rm -f "$DATA_DIR/daemon.pid" 2>/dev/null
fi
# Bản <= 1.2.0 (nhận ra nhờ file thermal_map.conf) đặt nice cho từng luồng: nhờ daemon mới trả về mặc định 1 lần
[ -f "$DATA_DIR/thermal_map.conf" ] && touch "$DATA_DIR/undo_old_nice"
rm -rf "$DATA_DIR/thermal_map.conf" "$DATA_DIR/topology.conf" "$DATA_DIR/runtime_state.conf" "$DATA_DIR/.apply.lock" 2>/dev/null

if [ -f "$CFG" ]; then
  ui_print "- $(t 'Giữ nguyên cài đặt hiện có của bạn' 'Kept your current settings')"
else
  ui_print "- $(t 'Dùng cài đặt mặc định: chế độ Cân bằng' 'Using the default settings: Balanced mode')"
fi

ui_print ""
ui_print "$(t 'Tính năng chính:' 'Key features:')"
ui_print "  1. $(t 'Đưa lệnh nặng của AntiGem vào nhóm CPU riêng, không tranh với màn hình' 'Moves heavy AntiGem commands into their own CPU group, away from the screen')"
ui_print "  2. $(t 'Tăng tốc phần vẽ khi AntiGem ở trên màn hình: chữ của AI ra đều, cuộn ít khựng' 'Speeds up drawing while AntiGem is on screen: even AI text, smoother scrolling')"
ui_print "  3. $(t 'Dọn Gradle rảnh còn giữ RAM/swap, không đụng bản build đang chạy' 'Cleans idle Gradle daemons, never a running build')"
ui_print "  4. $(t 'Trang WebUI đổi chế độ tức thì, không cần khởi động lại' 'WebUI switches modes at once, no reboot needed')"
ui_print ""
ui_print "$(t 'Khởi động lại máy để kích hoạt, hoặc mở WebUI / bấm Action.' 'Reboot to activate, or open WebUI / tap Action.')"
