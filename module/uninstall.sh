#!/system/bin/sh
# uninstall.sh — Gỡ sạch AntiGem Smooth & Cool Guard và trả tiến trình về mặc định (@huyzxr)

MODDIR="${0%/*}"
ENGINE="$MODDIR/bin/antigemsmooth.sh"
DATA_DIR="/data/adb/antigem_smooth"

if [ -f "$ENGINE" ]; then
  chmod 0755 "$ENGINE" 2>/dev/null
  "$ENGINE" restore_stock >/dev/null 2>&1
fi

# Đảm bảo dừng hẳn daemon nếu vẫn còn PID
if [ -f "$DATA_DIR/daemon.pid" ]; then
  _pid="$(tr -d ' \n\r' < "$DATA_DIR/daemon.pid" 2>/dev/null)"
  case "$_pid" in
    ''|*[!0-9]*) ;;
    *)
      case "$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null)" in
        *antigemsmooth*)
          kill "$_pid" 2>/dev/null
          sleep 1
          kill -9 "$_pid" 2>/dev/null
          ;;
      esac
      ;;
  esac
fi

# Xóa các cgroup tạm nếu rỗng
for _cg in \
  /dev/cpuset/antigem_bg /dev/cpuset/antigem_heavy \
  /dev/cpuctl/antigem_bg /dev/cpuctl/antigem_heavy \
  /dev/blkio/antigem_bg \
  /sys/fs/cgroup/antigem_bg /sys/fs/cgroup/antigem_heavy; do
  [ -d "$_cg" ] && rmdir "$_cg" 2>/dev/null
done

rm -rf "$DATA_DIR" 2>/dev/null
exit 0
