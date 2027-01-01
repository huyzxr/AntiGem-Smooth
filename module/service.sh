#!/system/bin/sh
# service.sh — Khởi chạy AntiGem Smooth & Cool Guard sau khi hệ thống boot xong (@huyzxr)

MODDIR="${0%/*}"
ENGINE="$MODDIR/bin/antigemsmooth.sh"
[ -x "$ENGINE" ] || chmod 0755 "$ENGINE" 2>/dev/null

wait_for() {
  _n="$1"; shift
  while [ "$_n" -gt 0 ] && ! "$@"; do
    sleep 2
    _n=$((_n - 1))
  done
}

booted() { [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; }
android_up() { settings get global device_provisioned >/dev/null 2>&1; }

wait_for 150 booted
sleep 12
wait_for 60 android_up

# Khởi động daemon siêu nhẹ (tự cách ly vào background cgroup)
if command -v setsid >/dev/null 2>&1; then
  setsid sh "$ENGINE" start </dev/null >/dev/null 2>&1 &
else
  sh "$ENGINE" start </dev/null >/dev/null 2>&1 &
fi
