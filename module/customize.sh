#!/system/bin/sh
# customize.sh — Trình cài đặt AntiGem Smooth & Cool Guard (@huyzxr)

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
ui_print "  AntiGem Smooth & Cool Guard v$VER"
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

# Dừng daemon cũ (nếu đang nâng cấp đè bản cũ) & xóa cache cảm biến/topology cũ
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
rm -f "$DATA_DIR/thermal_map.conf" "$DATA_DIR/topology.conf" 2>/dev/null
rm -rf "$DATA_DIR/.apply.lock" 2>/dev/null

if [ ! -f "$CFG" ]; then
  cat <<'EOF' > "$CFG"
ENABLED=1
PROFILE=balanced
THERMAL_GUARD=1
THERM_BATT_C=40
THERM_SKIN_C=45
THERM_CPU_C=76
CUSTOM_UCLAMP=0
QUOTA_ENABLE=1
IO_ISOLATE=1
OOM_GUARD=1
PROTECT_UI=1
AUTO_REAP_GRADLE=0
REAP_IDLE_MIN=10
POLL_SEC=3
LANG_UI=auto
CFG_VER=2
EOF
  ui_print "- $(t 'Đã tạo cấu hình mặc định (Chế độ Cân bằng + Bảo vệ nhiệt)' 'Created default config (Balanced + Thermal Guard)')"
else
  # Nâng cấp cấu hình v1.0.x -> v1.1.0 (cập nhật ngưỡng nhiệt cũ tránh báo nóng giả)
  _cfg_ver="$(grep '^CFG_VER=' "$CFG" 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d ' \r\n')"
  if [ "${_cfg_ver:-1}" -lt 2 ] 2>/dev/null; then
    sed -i \
      -e 's/^THERM_BATT_C=39$/THERM_BATT_C=40/' \
      -e 's/^THERM_SKIN_C=43$/THERM_SKIN_C=45/' \
      -e 's/^THERM_SKIN_C=42$/THERM_SKIN_C=45/' \
      -e 's/^THERM_CPU_C=66$/THERM_CPU_C=76/' \
      -e 's/^THERM_CPU_C=75$/THERM_CPU_C=76/' \
      -e 's/^CFG_VER=1$/CFG_VER=2/' "$CFG" 2>/dev/null
    grep -q '^CFG_VER=' "$CFG" 2>/dev/null || echo "CFG_VER=2" >> "$CFG"
    ui_print "- $(t 'Đã nâng cấp ngưỡng nhiệt v1.1.0 & giữ nguyên tùy chọn của bạn' 'Upgraded thermal thresholds to v1.1.0 while preserving settings')"
  else
    ui_print "- $(t 'Giữ nguyên cấu hình hiện có của bạn' 'Preserved your existing configuration')"
  fi
fi

ui_print ""
ui_print "$(t 'Tính năng chính:' 'Key features:')"
ui_print "  1. $(t 'Tách chroot AntiGem khỏi top-app & nhân Prime (giữ UI 120Hz mượt)' 'Isolates AntiGem chroot from top-app & Prime core (smooth UI)')"
ui_print "  2. $(t 'Giới hạn uclamp.max, băng thông CPU & nice chính xác (chống nóng)' 'Exact nice, uclamp.max & CPU quota caps to stop overheating')"
ui_print "  3. $(t 'Đẩy I/O nặng (git, rg, gradle, node) xuống blkio background' 'Moves heavy I/O (git, rg, gradle, node) to blkio background')"
ui_print "  4. $(t 'Bảo vệ nhiệt tự động + WebUI điều khiển tức thì không cần reboot' 'Automatic Thermal Guard + live WebUI with no reboot needed')"
ui_print ""
ui_print "$(t 'Khởi động lại máy để kích hoạt, hoặc mở WebUI / bấm Action.' 'Reboot to activate, or open WebUI / tap Action.')"
