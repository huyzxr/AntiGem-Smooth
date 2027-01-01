#!/system/bin/sh
# action.sh — Nút Action một chạm trong SukiSU Nova / KernelSU / Magisk / APatch (@huyzxr)

ENGINE="${0%/*}/bin/antigemsmooth.sh"
if [ ! -f "$ENGINE" ]; then
  echo "[!] Khong tim thay $ENGINE"
  exit 1
fi
[ -x "$ENGINE" ] || chmod 0755 "$ENGINE" 2>/dev/null

"$ENGINE" quick_boost
