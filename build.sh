#!/usr/bin/env sh
# build.sh — Kiểm chứng và đóng gói ZIP cho SukiSU Nova / KernelSU / APatch / Magisk (@huyzxr)
set -eu

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
MOD_DIR="$ROOT_DIR/module"
VER="$(grep '^version=' "$MOD_DIR/module.prop" | head -n 1 | cut -d= -f2)"
OUT_DIR="$ROOT_DIR/dist"
OUT_ZIP="$OUT_DIR/AntiGem_Smooth_v${VER}_huyzxr.zip"

fail() { echo "Loi: $1" >&2; exit 1; }

# 1. Kiểm tra đồng bộ số phiên bản
grep -q "^MOD_VER=\"$VER\"\$" "$MOD_DIR/bin/antigemsmooth.sh" || fail "MOD_VER trong bin/antigemsmooth.sh khac $VER"
grep -q "id=\"verPill\" class=\"ver-pill\">v$VER<" "$MOD_DIR/webroot/index.html" || fail "verPill trong webroot/index.html khac $VER"
grep -q "const MOD_VER = \"$VER\";" "$MOD_DIR/webroot/index.html" || fail "MOD_VER trong JS khac $VER"

# Đồng bộ bản xem trước WebUI cho GitHub Pages
mkdir -p "$ROOT_DIR/docs"
cp "$MOD_DIR/webroot/index.html" "$ROOT_DIR/docs/webui-preview.html"

# 2. Kiểm tra cú pháp toàn bộ shell script (POSIX sh)
for f in META-INF/com/google/android/update-binary customize.sh service.sh action.sh uninstall.sh bin/antigemsmooth.sh; do
  sh -n "$MOD_DIR/$f" || fail "Loi cu phap sh: $f"
  if command -v dash >/dev/null 2>&1; then
    dash -n "$MOD_DIR/$f" || fail "Loi cu phap dash: $f"
  fi
done

# 3. Kiểm tra cú pháp JavaScript trong WebUI
if command -v node >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  TMP_JS="$(mktemp /tmp/antigemsmooth_webui.XXXXXX.js)"
  trap 'rm -f "$TMP_JS"' EXIT
  python3 - "$MOD_DIR/webroot/index.html" "$TMP_JS" <<'PY'
import re, sys
html = open(sys.argv[1], encoding="utf-8").read()
scripts = re.findall(r"<script[^>]*>(.*?)</script>", html, re.S)
assert scripts, "No <script> block found"
open(sys.argv[2], "w", encoding="utf-8").write("\n".join(scripts))
PY
  node --check "$TMP_JS" || fail "Loi cu phap JS trong webroot/index.html"
fi

# 4. Cấp quyền chuẩn trước khi nén
chmod 0755 \
  "$MOD_DIR/META-INF/com/google/android/update-binary" \
  "$MOD_DIR/customize.sh" \
  "$MOD_DIR/service.sh" \
  "$MOD_DIR/action.sh" \
  "$MOD_DIR/uninstall.sh" \
  "$MOD_DIR/bin/antigemsmooth.sh"

mkdir -p "$OUT_DIR"
rm -f "$OUT_ZIP"

(cd "$MOD_DIR" && zip -r9 "$OUT_ZIP" META-INF module.prop skip_mount customize.sh service.sh action.sh uninstall.sh bin webroot)

echo "============================================"
echo "Built OK: $OUT_ZIP"
ls -lh "$OUT_ZIP"
sha256sum "$OUT_ZIP" 2>/dev/null || true
echo "============================================"
