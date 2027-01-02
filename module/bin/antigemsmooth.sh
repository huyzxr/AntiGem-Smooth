#!/system/bin/sh
# ==============================================================================
# antigemsmooth.sh — Bộ máy & daemon của AntiGem Smooth (@huyzxr)
# Chạy trên SukiSU Nova / KernelSU / APatch / Magisk, với mksh, BusyBox ash hoặc dash.
#
# Tiến trình Linux của AntiGem sinh ra trong nhóm top-app nên tranh CPU với app trên màn hình.
# Daemon đưa tiến trình gốc của phiên AntiGem vào nhóm riêng MỘT lần; mọi lệnh sinh ra sau đó
# tự nằm trong nhóm ấy, nên mỗi vòng chỉ cần xem tiến trình mới.
# Khi AntiGem ở trên màn hình, daemon còn tăng tốc phần vẽ của app (xem "Tăng tốc màn hình").
# Khi rời AntiGem, lệnh nặng được chạy nhanh hơn (xem away_state).
# Phần lặp lại chỉ dùng lệnh có sẵn của shell: bản 1.2.0 tạo ~300 tiến trình con mỗi vòng
# và ăn 60-70% một nhân nhỏ.
# ==============================================================================

MOD_VER="1.5.0"
TOPO_VER="3"
SCAN_SEC=30        # chu kỳ quét toàn máy tìm phiên AntiGem mới
GPU_SLEEP_MS=300   # GPU chỉ ngủ sau chừng này mili giây không có việc (mặc định trên V2352A: 80)
DRAW_MIN=512       # mức CPU tối thiểu cho luồng vẽ của AntiGem (0-1024)
KEEP_SEC=600       # rời AntiGem chừng này giây mới trả lại phần tăng tốc, để quay lại là mượt ngay

DATA_DIR="/data/adb/antigem_smooth"
CFG="$DATA_DIR/config.conf"
PID_FILE="$DATA_DIR/daemon.pid"
LOG_FILE="$DATA_DIR/antigemsmooth.log"
TOPO_CACHE="$DATA_DIR/topology.conf"
STATE_FILE="$DATA_DIR/runtime_state.conf"
OLD_NICE_FLAG="$DATA_DIR/undo_old_nice"
BOOST_FILE="$DATA_DIR/ui_boost"   # "<pid app> <idle_timer gốc>": còn file này là còn thứ phải trả lại
GPU_TIMER="/sys/class/kgsl/kgsl-3d0/idle_timer"

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/sbin:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

CFG_KEYS="ENABLED PROFILE UI_BOOST AWAY_FAST CUSTOM_UCLAMP QUOTA_ENABLE IO_ISOLATE OOM_GUARD AUTO_REAP_GRADLE REAP_IDLE_MIN POLL_SEC LANG_UI"
STATE_KEYS="BG_CPUS HEAVY_CPUS UI_RESERVED_CPUS HEAVY_UCLAMP AWAY_CPUS AWAY_UCLAMP BOOST_LAST CGROUP_CPUSET_OK CGROUP_CPUCTL_OK CGROUP_BLKIO_OK CGROUP_UCLAMP_OK CGROUP_QUOTA_OK"

[ -d "$DATA_DIR" ] || mkdir -p "$DATA_DIR"

# ------------------------------------------------------------------------------
# Tiện ích không tạo tiến trình con
# ------------------------------------------------------------------------------
# Đọc dòng đầu của 1 file vào $R
rd() {
  R=""
  [ -r "$1" ] && IFS= read -r R < "$1"
  [ -n "$R" ]
}

# num <giá trị> <mặc định> <min> <max> -> $N
num() {
  case "$1" in ''|*[!0-9]*) N="$2"; return ;; esac
  N="$1"
  [ "$N" -lt "$3" ] && N="$3"
  [ "$N" -gt "$4" ] && N="$4"
}

now() { rd /proc/uptime; NOW="${R%%.*}"; }

# Tổng tick CPU đã dùng của 1 tiến trình -> $TK
ticks() {
  TK=0
  rd "/proc/$1/stat" || return 1
  set -- ${R##*) }
  TK=$((${12} + ${13}))
}

log_msg() {
  if [ -f "$LOG_FILE" ] && [ "$(wc -c < "$LOG_FILE")" -gt 40960 ]; then
    tail -n 120 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
  fi
  echo "[$(date '+%H:%M:%S')] $*" >> "$LOG_FILE"
}

# ------------------------------------------------------------------------------
# Cấu hình
# ------------------------------------------------------------------------------
load_config() {
  ENABLED=1; PROFILE=balanced; UI_BOOST=1; AWAY_FAST=1
  CUSTOM_UCLAMP=0; QUOTA_ENABLE=1; IO_ISOLATE=1; OOM_GUARD=1
  AUTO_REAP_GRADLE=0; REAP_IDLE_MIN=10; POLL_SEC=3; LANG_UI=auto

  if [ -f "$CFG" ]; then
    while IFS='=' read -r _k _v; do
      case "$_k" in ''|*[!A-Z_]*) continue ;; esac
      _v="${_v%%[!A-Za-z0-9_]*}"
      case " $CFG_KEYS " in *" $_k "*) [ -n "$_v" ] && eval "$_k=\$_v" ;; esac
    done < "$CFG"
  fi

  case "$PROFILE" in cool|balanced|smooth_build|stock) ;; *) PROFILE=balanced ;; esac
  num "$CUSTOM_UCLAMP" 0 0 95;   CUSTOM_UCLAMP="$N"
  num "$REAP_IDLE_MIN" 10 3 60;  REAP_IDLE_MIN="$N"
  num "$POLL_SEC" 3 2 15;        POLL_SEC="$N"
}

is_off() { [ "$ENABLED" != "1" ] || [ "$PROFILE" = "stock" ]; }

save_config() {
  for _k in $CFG_KEYS; do eval "echo \"$_k=\$$_k\""; done > "$CFG.tmp.$$" && mv "$CFG.tmp.$$" "$CFG"
}

write_state() {
  for _k in $STATE_KEYS; do eval "echo \"$_k='\$$_k'\""; done > "$STATE_FILE.tmp.$$" && mv "$STATE_FILE.tmp.$$" "$STATE_FILE"
}

# ------------------------------------------------------------------------------
# Tiện ích chuyển danh sách CPU thành range (0-5) và hex mask (3f)
# ------------------------------------------------------------------------------
cpus_to_range() {
  _out=""
  _start=""
  _prev=""
  for _c in $*; do
    if [ -z "$_start" ]; then
      _start="$_c"; _prev="$_c"
    elif [ "$_c" -eq $((_prev + 1)) ] 2>/dev/null; then
      _prev="$_c"
    else
      if [ "$_start" = "$_prev" ]; then _seg="$_start"; else _seg="${_start}-${_prev}"; fi
      _out="${_out:+${_out},}${_seg}"
      _start="$_c"; _prev="$_c"
    fi
  done
  if [ -n "$_start" ]; then
    if [ "$_start" = "$_prev" ]; then _seg="$_start"; else _seg="${_start}-${_prev}"; fi
    _out="${_out:+${_out},}${_seg}"
  fi
  printf '%s' "$_out"
}

cpus_to_hexmask() {
  _mask=0
  for _c in $*; do
    [ "$_c" -lt 30 ] 2>/dev/null || continue
    _mask=$((_mask | (1 << _c)))
  done
  printf '%x' "$_mask"
}

take_first_n_sorted() {
  _n="$1"; shift
  _i=0; _res=""
  for _item in $*; do
    [ "$_i" -ge "$_n" ] && break
    _res="$_res $_item"
    _i=$((_i + 1))
  done
  printf '%s\n' $_res | sort -n | tr '\n' ' '
}

# ------------------------------------------------------------------------------
# Chia nhân CPU cho từng chế độ, xếp từ nhân yếu đến nhân mạnh (mọi máy Android)
# ------------------------------------------------------------------------------
detect_topology() {
  if [ -f "$TOPO_CACHE" ]; then
    _tv=""
    . "$TOPO_CACHE"
    if [ "${_tv:-}" = "$TOPO_VER" ] && [ "${NCPU:-0}" -gt 0 ] 2>/dev/null; then
      return 0
    fi
  fi

  _pairs=""; NCPU=0; _min_f=99999999; _little_cnt=0
  for _idx in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    _dir="/sys/devices/system/cpu/cpu$_idx"
    [ -d "$_dir" ] || continue
    NCPU=$((NCPU + 1))
    _f="$(cat "$_dir/cpufreq/cpuinfo_max_freq" 2>/dev/null)"
    [ -z "$_f" ] && _f="$(cat "$_dir/cpu_capacity" 2>/dev/null)"
    [ -z "$_f" ] && _f=1000000
    [ "$_f" -gt 10000 ] 2>/dev/null && _f=$((_f / 1000))
    if [ "$_f" -lt "$_min_f" ]; then _min_f="$_f"; _little_cnt=1
    elif [ "$_f" -eq "$_min_f" ]; then _little_cnt=$((_little_cnt + 1)); fi
    _pairs="${_pairs}${_f}:${_idx}
"
  done
  [ "$NCPU" -eq 0 ] && NCPU=4
  [ "$_little_cnt" -ge "$NCPU" ] && _little_cnt=$((NCPU / 2))   # mọi nhân giống nhau
  _sorted_idx="$(printf '%s' "$_pairs" | sort -t: -k1,1n -k2,2n | cut -d: -f2 | tr '\n' ' ')"

  # Số nhân cho lệnh nặng. Lệnh nặng không bao giờ được dùng 2 nhân mạnh nhất.
  if [ "$NCPU" -ge 8 ]; then
    _n_cool=$((NCPU - 4)); _n_bal=$((NCPU - 3)); _n_fast=$((NCPU - 2))
    [ "$_n_cool" -lt "$_little_cnt" ] && _n_cool="$_little_cnt"
    [ "$_n_bal" -lt "$_little_cnt" ] && _n_bal="$_little_cnt"
  elif [ "$NCPU" -ge 6 ]; then _n_cool=2; _n_bal=3; _n_fast=4
  else _n_cool=1; _n_bal=2; _n_fast=2
  fi

  _ids="$(take_first_n_sorted $((NCPU - 1)) $_sorted_idx)"; CTRL_CPUS="$(cpus_to_range $_ids)"; CTRL_MASK="$(cpus_to_hexmask $_ids)"
  _ids="$(take_first_n_sorted "$_n_cool" $_sorted_idx)";    COOL_CPUS="$(cpus_to_range $_ids)"; COOL_MASK="$(cpus_to_hexmask $_ids)"
  _ids="$(take_first_n_sorted "$_n_bal" $_sorted_idx)";     BAL_CPUS="$(cpus_to_range $_ids)";  BAL_MASK="$(cpus_to_hexmask $_ids)"
  _ids="$(take_first_n_sorted "$_n_fast" $_sorted_idx)";    FAST_CPUS="$(cpus_to_range $_ids)"; FAST_MASK="$(cpus_to_hexmask $_ids)"
  ALL_CPUS="$(cpus_to_range $(take_first_n_sorted "$NCPU" $_sorted_idx))"

  {
    echo "_tv=$TOPO_VER"
    for _k in NCPU ALL_CPUS CTRL_CPUS CTRL_MASK COOL_CPUS COOL_MASK BAL_CPUS BAL_MASK FAST_CPUS FAST_MASK; do eval "echo \"$_k='\$$_k'\""; done
  } > "$TOPO_CACHE.tmp.$$" && mv "$TOPO_CACHE.tmp.$$" "$TOPO_CACHE"
}

compute_ui_reserved() {
  _bg_mask=$((0x${1:-0}))
  _res=""
  _i=0
  while [ "$_i" -lt "${NCPU:-8}" ]; do
    if [ $((_bg_mask & (1 << _i))) -eq 0 ]; then
      _res="$_res $_i"
    fi
    _i=$((_i + 1))
  done
  if [ -z "$_res" ]; then printf '%s' "none"; else cpus_to_range $_res; fi
}

# ------------------------------------------------------------------------------
# Nhiệt độ, chỉ để hiển thị (đơn vị 0,1 độ C). Dò cảm biến mỗi lần vì số thứ tự zone có thể đổi sau khi khởi động lại.
# ------------------------------------------------------------------------------
find_sensors() {
  TZ_SKIN=""; TZ_CPU=""; _sp=99; _cp=99
  for _tz in /sys/class/thermal/thermal_zone*; do
    rd "$_tz/type" || continue
    case "$R" in
      tz_shell)                _p=1 ;;
      shell_front|shell_back)  _p=2 ;;
      quiet_therm|quiet-therm) _p=3 ;;
      skin-therm*|skin_therm*) _p=4 ;;
      msm-skin-therm)          _p=5 ;;
      xo-therm*|xo_therm*)     _p=6 ;;
      *)                       _p=99 ;;
    esac
    [ "$_p" -lt "$_sp" ] && { _sp="$_p"; TZ_SKIN="$_tz/temp"; }
    case "$R" in
      cpuss-0)                              _p=1 ;;
      cpuss-1)                              _p=2 ;;
      cpu-1-1-1|cpu-1-0-0)                  _p=3 ;;
      cpu-0-0-0|soc_thermal|soc-thermal)    _p=4 ;;
      mtktscpu|tsens_tz_sensor0|cpu_therm*) _p=5 ;;
      *cpu*)                                _p=8 ;;
      *)                                    _p=99 ;;
    esac
    [ "$_p" -lt "$_cp" ] && { _cp="$_p"; TZ_CPU="$_tz/temp"; }
  done
}

to_tenths() {
  case "$1" in ''|*[!0-9]*) T10=0; return ;; esac
  if [ "$1" -gt 1000 ]; then T10=$(($1 / 100))
  elif [ "$1" -gt 150 ]; then T10="$1"
  else T10=$(($1 * 10))
  fi
}

read_temps() {
  rd /sys/class/power_supply/battery/temp; to_tenths "$R"; TEMP_BATT_10="$T10"
  if [ -n "$TZ_SKIN" ]; then rd "$TZ_SKIN"; to_tenths "$R"; TEMP_SKIN_10="$T10"; else TEMP_SKIN_10="$TEMP_BATT_10"; fi
  if [ -n "$TZ_CPU" ]; then rd "$TZ_CPU"; to_tenths "$R"; TEMP_CPU_10="$T10"; else TEMP_CPU_10=0; fi
}

# ------------------------------------------------------------------------------
# Thông số theo chế độ
# ------------------------------------------------------------------------------
# Nhóm điều khiển (cầu nối, agent) là nơi chữ của AI đi qua để lên màn hình mà lại dùng rất ít CPU, nên chế độ
# nào cũng được chạy thoáng. Chỉ lệnh nặng bị giới hạn theo chế độ.
resolve_params() {
  BG_CPUS="$CTRL_CPUS"; BG_MASK="$CTRL_MASK"
  # HEAVY_NICE chỉ dùng cho máy không có nhóm CPU (cpuctl)
  case "$PROFILE" in
    cool)         HEAVY_CPUS="$COOL_CPUS"; HEAVY_MASK="$COOL_MASK"; HEAVY_UCLAMP=38; HEAVY_SHARES=128; HEAVY_QUOTA=180000; HEAVY_NICE=14 ;;
    smooth_build) HEAVY_CPUS="$FAST_CPUS"; HEAVY_MASK="$FAST_MASK"; HEAVY_UCLAMP=70; HEAVY_SHARES=256; HEAVY_QUOTA=400000; HEAVY_NICE=10 ;;
    *)            HEAVY_CPUS="$BAL_CPUS";  HEAVY_MASK="$BAL_MASK";  HEAVY_UCLAMP=52; HEAVY_SHARES=192; HEAVY_QUOTA=260000; HEAVY_NICE=12 ;;
  esac
  AWAY_CPUS="$FAST_CPUS"; AWAY_UCLAMP=70   # khi rời AntiGem: mức "Build mượt"
  [ "$CUSTOM_UCLAMP" -ge 25 ] && { HEAVY_UCLAMP="$CUSTOM_UCLAMP"; AWAY_UCLAMP="$CUSTOM_UCLAMP"; }
  PARAMS="$PROFILE $HEAVY_UCLAMP $AWAY_FAST $QUOTA_ENABLE $IO_ISOLATE $OOM_GUARD"
}

# ------------------------------------------------------------------------------
# Nhóm CPU của module (cgroup v1 của Android). Chỉ ghi khi thông số đổi.
# ------------------------------------------------------------------------------
detect_cgroups() {
  CPUSET_ROOT=""; CPUCTL_ROOT=""; BLKIO_ROOT=""
  { [ -e /dev/cpuset/cpus ] || [ -e /dev/cpuset/cpuset.cpus ]; } && CPUSET_ROOT=/dev/cpuset
  [ -e /dev/cpuctl/cgroup.procs ] && CPUCTL_ROOT=/dev/cpuctl
  [ -e /dev/blkio/cgroup.procs ] && BLKIO_ROOT=/dev/blkio
  if [ -z "$CPUSET_ROOT" ] || [ -z "$CPUCTL_ROOT" ]; then
    while read -r _ _mp _fs _opts _; do
      [ "$_fs" = "cgroup" ] || continue
      case ",$_opts," in *,cpuset,*) [ -z "$CPUSET_ROOT" ] && CPUSET_ROOT="$_mp" ;; esac
      case ",$_opts," in *,cpu,*)    [ -z "$CPUCTL_ROOT" ] && CPUCTL_ROOT="$_mp" ;; esac
      case ",$_opts," in *,blkio,*)  [ -z "$BLKIO_ROOT" ]  && BLKIO_ROOT="$_mp" ;; esac
    done < /proc/mounts
  fi
  # Trọng số blkio chỉ có tác dụng khi kernel đang dùng bộ lập lịch BFQ (đo trên V2352A/vkyber: không đổi gì)
  IO_SUPPORTED=0
  if [ -n "$BLKIO_ROOT" ]; then
    for _q in /sys/block/sda/queue/scheduler /sys/block/mmcblk0/queue/scheduler; do
      rd "$_q" && case "$R" in *"[bfq]"*) IO_SUPPORTED=1 ;; esac
    done
  fi
}

cpuset_group() {
  [ -d "$1" ] || mkdir "$1" || return 1
  _pre=""; [ -e "$1/cpus" ] || _pre="cpuset."
  rd "$CPUSET_ROOT/${_pre}mems"; _mems="${R:-0}"
  rd "$1/${_pre}mems"; [ "$R" = "$_mems" ] || echo "$_mems" > "$1/${_pre}mems" || return 1
  rd "$1/${_pre}cpus"; [ "$R" = "$2" ] || echo "$2" > "$1/${_pre}cpus" || return 1
}

cpuctl_group() {
  [ -d "$1" ] || mkdir "$1" || return 1
  [ -e "$1/cpu.uclamp.min" ] && echo 0 > "$1/cpu.uclamp.min"
  if [ -e "$1/cpu.uclamp.max" ]; then echo "$2" > "$1/cpu.uclamp.max" && CGROUP_UCLAMP_OK=1; fi
  [ -e "$1/cpu.shares" ] && echo "$3" > "$1/cpu.shares"
  if [ -e "$1/cpu.cfs_quota_us" ]; then
    if [ "$QUOTA_ENABLE" = "1" ] && [ "$4" -gt 0 ]; then
      echo 100000 > "$1/cpu.cfs_period_us"; echo "$4" > "$1/cpu.cfs_quota_us" && CGROUP_QUOTA_OK=1
    else
      echo -1 > "$1/cpu.cfs_quota_us"
    fi
  fi
  return 0
}

apply_groups() {
  CGROUP_CPUSET_OK=0; CGROUP_CPUCTL_OK=0; CGROUP_UCLAMP_OK=0; CGROUP_QUOTA_OK=0; CGROUP_BLKIO_OK=0
  if [ "$AWAY" = "1" ]; then set -- "$AWAY_CPUS" "$AWAY_UCLAMP" 256 400000
  else set -- "$HEAVY_CPUS" "$HEAVY_UCLAMP" "$HEAVY_SHARES" "$HEAVY_QUOTA"; fi
  if [ -n "$CPUSET_ROOT" ] && cpuset_group "$CPUSET_ROOT/antigem_bg" "$BG_CPUS" \
    && cpuset_group "$CPUSET_ROOT/antigem_heavy" "$1"; then CGROUP_CPUSET_OK=1; fi
  if [ -n "$CPUCTL_ROOT" ] && cpuctl_group "$CPUCTL_ROOT/antigem_bg" 100 1024 -1 \
    && cpuctl_group "$CPUCTL_ROOT/antigem_heavy" "$2" "$3" "$4"; then CGROUP_CPUCTL_OK=1; fi
  if [ "$IO_SUPPORTED" = "1" ] && [ "$IO_ISOLATE" = "1" ]; then
    [ -d "$BLKIO_ROOT/antigem_bg" ] || mkdir "$BLKIO_ROOT/antigem_bg"
    for _w in blkio.bfq.weight blkio.weight; do
      [ -e "$BLKIO_ROOT/antigem_bg/$_w" ] && echo 100 > "$BLKIO_ROOT/antigem_bg/$_w" && CGROUP_BLKIO_OK=1
    done
  fi
  UI_RESERVED_CPUS="$(compute_ui_reserved "$BG_MASK")"
}

# ------------------------------------------------------------------------------
# Xếp tiến trình vào nhóm
# ------------------------------------------------------------------------------
# 0 = tiến trình điều khiển (cầu nối, agent), 1 = lệnh/worker, 2 = đã thoát
is_core() {
  rd "/proc/$1/comm" || return 2
  case "$R" in
    agy_ide_bridge|agy|claude|opencode|codex|su|sshd|login) return 0 ;;
    node|MainThread|bun) ;;   # agent viết bằng JavaScript: phải xem dòng lệnh, chỉ 1 lần giữa 2 lần quét
    *) return 1 ;;
  esac
  case " $CORE_SEEN " in *" $1 "*) return 0 ;; esac
  case "$(tr '\0' ' ' < "/proc/$1/cmdline")" in
    *agy_ide_bridge*|*"/bin/agy "*|*"/bin/claude "*|*"/bin/opencode "*|*"/bin/codex "*) CORE_SEEN="$CORE_SEEN $1"; return 0 ;;
  esac
  return 1
}

# put_pid <pid> <bg|heavy>
put_pid() {
  [ "$CGROUP_CPUSET_OK" = "1" ] && echo "$1" > "$CPUSET_ROOT/antigem_$2/cgroup.procs"
  [ "$CGROUP_CPUCTL_OK" = "1" ] && echo "$1" > "$CPUCTL_ROOT/antigem_$2/cgroup.procs"
  [ "$CGROUP_BLKIO_OK" = "1" ] && echo "$1" > "$BLKIO_ROOT/antigem_bg/cgroup.procs"
  [ "$2" = "heavy" ] && [ "$OOM_GUARD" = "1" ] && rd "/proc/$1/oom_score_adj" && [ "$R" -lt 250 ] && echo 300 > "/proc/$1/oom_score_adj"
  [ "$CGROUP_CPUSET_OK$CGROUP_CPUCTL_OK" = "11" ] || fallback_pid "$1" "$2"
}

# Máy thiếu cpuset/cpuctl: chỉnh từng tiến trình, mỗi tiến trình 1 lần cho mỗi bộ thông số
fallback_pid() {
  case " $FB_DONE " in *" $1 "*) return ;; esac
  [ "${#FB_DONE}" -gt 4000 ] && FB_DONE=""
  FB_DONE="$FB_DONE $1"
  if [ "$2" = "heavy" ]; then _ni="$HEAVY_NICE"; _ma="$HEAVY_MASK"; else _ni=0; _ma="$BG_MASK"; fi
  [ "$CGROUP_CPUSET_OK" = "1" ] || for _t in "/proc/$1/task/"*; do taskset -p "$_ma" "${_t##*/}" >/dev/null; done
  [ "$CGROUP_CPUCTL_OK" = "1" ] || set_nice "$1" "$_ni"
}

# Giá trị nice ghi trong 1 file stat -> $NI
nice_of() {
  NI=0
  rd "$1" || return 1
  set -- ${R##*) }
  NI="${17}"
}

# Đặt nice cho mọi luồng. Chỉ HẠ ưu tiên, trừ khi có tham số thứ 3: không nâng lệnh đã tự hạ bằng "nice".
set_nice() {
  for _t in "/proc/$1/task/"*; do
    nice_of "$_t/stat" || continue
    [ "$NI" -eq "$2" ] && continue
    [ -z "$3" ] && [ "$NI" -gt "$2" ] && continue
    renice_to "${_t##*/}" "$NI" "$2"
  done
}

# renice của Toybox và BusyBox cộng dồn khi có -n; util-linux đặt tuyệt đối. Thử kiểu cộng dồn rồi kiểm tra lại.
renice_to() {
  renice -n $(($3 - $2)) -p "$1" >/dev/null
  nice_of "/proc/$1/stat"; [ "$NI" = "$3" ] || renice -n "$3" -p "$1" >/dev/null
}

# Đọc hết danh sách PID của 1 nhóm rồi mới xử lý: vừa đọc vừa chuyển tiến trình thì có thể sót -> $PL
pids_in() {
  PL=""
  [ -r "$1/cgroup.procs" ] || return
  while read -r _l; do PL="$PL $_l"; done < "$1/cgroup.procs"
}

group_root() { if [ -d "$CPUSET_ROOT/antigem_bg" ]; then GROOT="$CPUSET_ROOT"; else GROOT="$CPUCTL_ROOT"; fi; }

# PID đang nằm trong nhóm của module -> $MEMBERS
members() {
  group_root
  pids_in "$GROOT/antigem_bg"; MEMBERS="$PL"
  pids_in "$GROOT/antigem_heavy"; MEMBERS="$MEMBERS$PL"
  [ -n "$MEMBERS" ] || MEMBERS="$(antigem_pids)"
}

in_group() {
  while IFS=: read -r _ _ctl _path; do
    case "$_ctl:$_path" in cpuset:/antigem_*) return 0 ;; esac
    [ -z "$CPUSET_ROOT" ] && case "$_path" in /antigem_*) return 0 ;; esac
  done < "/proc/$1/cgroup"
  return 1
}

# Tiến trình AntiGem = tiến trình có thư mục gốc "/" trỏ vào chroot của AntiGem
antigem_pids() {
  ls -l /proc/[0-9]*/root | sed -n 's#^.*/proc/\([0-9]*\)/root -> .*/antigem.*$#\1#p'
}

# Quét toàn máy, đưa phiên AntiGem còn nằm ngoài vào nhóm
discover() {
  TOTAL=0; MOVED=0; CORE_SEEN=""
  for _d in $(antigem_pids); do
    TOTAL=$((TOTAL + 1))
    in_group "$_d" && continue
    is_core "$_d"
    case $? in
      0) put_pid "$_d" bg;    MOVED=$((MOVED + 1)) ;;
      1) put_pid "$_d" heavy; MOVED=$((MOVED + 1)) ;;
    esac
  done
  # agent mở từ terminal (bash) sinh ra trong nhóm nặng: đưa về nhóm điều khiển
  group_root; pids_in "$GROOT/antigem_heavy"
  for _n in $PL; do
    rd "/proc/$_n/comm" && case "$R" in agy_ide_bridge|agy|claude|opencode|codex) put_pid "$_n" bg ;; esac
  done
}

# Lệnh mới sinh trong nhóm điều khiển -> chuyển sang nhóm nặng
sort_new() {
  group_root; pids_in "$GROOT/antigem_bg"
  for _n in $PL; do
    is_core "$_n"
    [ $? -eq 1 ] && put_pid "$_n" heavy
  done
}

# Xem nhóm top-app một lượt:
# - AntiGem đang ở trên màn hình? -> $UI_PID
# - vừa mở phiên mới? (cầu nối mới sinh luôn nằm trong top-app) -> $NEW_BR. Mỗi cầu nối chỉ gọi quét sớm 1 lần:
#   cầu nối không chuyển nhóm được thì chờ lượt quét thường
look_top_app() {
  UI_PID=""; NEW_BR=0
  pids_in "$CPUSET_ROOT/top-app"
  for _n in $PL; do
    rd "/proc/$_n/comm" || continue
    case "$R" in
      ai.antigem) [ -n "$UI_PID" ] || UI_PID="$_n" ;;
      agy_ide_bridge) case " $BR_SEEN " in *" $_n "*) ;; *) BR_SEEN="$BR_SEEN $_n"; NEW_BR=1 ;; esac ;;
    esac
  done
}

# AntiGem không ở trên màn hình (đang ở app khác, hoặc đã tắt màn hình) -> AWAY=1: lệnh nặng không còn tranh chỗ
# với phần vẽ của AntiGem nên được chạy ở mức "Build mượt". Đo trên V2352A khi có lệnh nặng chạy ngầm: màn hình chính
# trễ 1,3% khung hình như khi không có lệnh, app khác mở trong 377 ms (Siêu mát: 362 ms, không có lệnh: 317 ms).
# Cho lệnh 7 nhân và hết xung, dù ưu tiên thấp nhất, thì lên 433 ms nên không dùng. Trả về 0 khi vừa đổi.
away_state() {
  _aw=0
  [ "$AWAY_FAST" = "1" ] && [ -z "$UI_PID" ] && [ -r "$CPUSET_ROOT/top-app/cgroup.procs" ] && _aw=1
  [ "$_aw" != "$AWAY" ] || return 1
  AWAY="$_aw"
}

# Áp lại công tắc OOM và I/O cho tiến trình đã ở trong nhóm
sync_members() {
  members
  for _m in $MEMBERS; do
    if rd "/proc/$_m/oom_score_adj"; then
      if [ "$OOM_GUARD" != "1" ]; then
        [ "$R" -eq 300 ] && echo 0 > "/proc/$_m/oom_score_adj"
      elif [ "$R" -lt 250 ]; then
        is_core "$_m"
        [ $? -eq 1 ] && echo 300 > "/proc/$_m/oom_score_adj"
      fi
    fi
    if [ "$CGROUP_BLKIO_OK" = "1" ]; then echo "$_m" > "$BLKIO_ROOT/antigem_bg/cgroup.procs"
    elif [ "$IO_SUPPORTED" = "1" ]; then blkio_default "$_m"
    fi
  done
}

blkio_default() {
  if [ -d "$BLKIO_ROOT/top" ]; then echo "$1" > "$BLKIO_ROOT/top/cgroup.procs"; else echo "$1" > "$BLKIO_ROOT/cgroup.procs"; fi
}

# Bản <= 1.2.0 đặt nice/ionice cho từng luồng; trả về mặc định (chỉ các giá trị mà bản đó dùng)
undo_old_nice() {
  nice_of "/proc/$1/stat" || return
  case "$NI" in
    4|6|8|10|12|14|16) set_nice "$1" 0 force; ionice -c 2 -n 4 -p "$1" >/dev/null ;;
  esac
}

# ------------------------------------------------------------------------------
# Tăng tốc màn hình: bật khi AntiGem hiện trên màn hình, trả lại khi đã rời app quá KEEP_SEC giây
# Đo trên V2352A lúc AI trả lời: chữ ra khoảng 10 lần mỗi giây, mà GPU ngủ sau 80 ms và mất 10-17 ms để thức dậy,
# nên cứ nghỉ hơn 80 ms là 30-47% khung hình phải chờ GPU. Luồng vẽ thì bị chạy ở xung thấp vì mỗi lần chỉ có chút việc.
# Bản 1.4.0 trả lại ngay khi rời app, nên mỗi lần quay lại có tới 3 giây chưa được tăng tốc.
# ------------------------------------------------------------------------------
# clamp_draw <pid app> <mức CPU tối thiểu, -1 = mặc định>: luồng chính và các luồng RenderThread
clamp_draw() {
  _dt="$1"
  for _t in "/proc/$1/task/"*; do
    rd "$_t/comm" && [ "$R" = "RenderThread" ] && _dt="$_dt ${_t##*/}"
  done
  for _t in $_dt; do uclampset -m "$2" -p "$_t" >/dev/null; done
}

screen_boost() {
  if [ "$UI_BOOST" != "1" ] || [ -z "$UI_PID" ]; then
    [ -n "$BOOST_PID" ] && { [ "$UI_BOOST" != "1" ] || [ $((NOW - _ui_seen)) -ge "$KEEP_SEC" ]; } && boost_off
    return
  fi
  _ui_seen="$NOW"
  if [ "$UI_PID" != "$BOOST_PID" ]; then
    boost_off
    rd "$GPU_TIMER"; echo "$UI_PID ${R:-0}" > "$BOOST_FILE"
    [ -n "$BOOST_LAST" ] || log_msg "AntiGem lên màn hình: bật tăng tốc${R:+ (GPU ngủ sau $R -> $GPU_SLEEP_MS ms)}"
    BOOST_PID="$UI_PID"; BOOST_LAST="$(date '+%H:%M')"; _next_clamp=0
    write_state
  fi
  rd "$GPU_TIMER" && [ "$R" -lt "$GPU_SLEEP_MS" ] && echo "$GPU_SLEEP_MS" > "$GPU_TIMER"
  [ "$NOW" -lt "$_next_clamp" ] || { clamp_draw "$UI_PID" "$DRAW_MIN"; _next_clamp=$((NOW + SCAN_SEC)); }
}

boost_off() {
  BOOST_PID=""
  rd "$BOOST_FILE" || return
  _bp="${R%% *}"; _gt="${R##* }"
  rm -f "$BOOST_FILE"
  rd "/proc/$_bp/comm" && [ "$R" = "ai.antigem" ] && clamp_draw "$_bp" -1
  rd "$GPU_TIMER" && [ "$R" = "$GPU_SLEEP_MS" ] && [ "$_gt" -gt 0 ] && echo "$_gt" > "$GPU_TIMER"
}

# ------------------------------------------------------------------------------
# Trả mọi thứ về mặc định
# ------------------------------------------------------------------------------
stock_params() {
  BG_CPUS="$ALL_CPUS"; HEAVY_CPUS="$ALL_CPUS"; AWAY_CPUS="$ALL_CPUS"; UI_RESERVED_CPUS=none; HEAVY_UCLAMP=100; AWAY_UCLAMP=100
  CGROUP_CPUSET_OK=0; CGROUP_CPUCTL_OK=0; CGROUP_BLKIO_OK=0; CGROUP_UCLAMP_OK=0; CGROUP_QUOTA_OK=0
}

restore_stock() {
  boost_off
  # Chỉ trả nice khi chính module (hoặc bản <= 1.2.0) đã đặt: không đụng lệnh tự chạy với "nice"
  _cnt=0; _undo=0
  { [ -f "$OLD_NICE_FLAG" ] || [ -z "$CPUCTL_ROOT" ]; } && _undo=1
  members
  for _p in $MEMBERS; do
    [ -d "/proc/$_p" ] || continue
    [ -d "$CPUSET_ROOT/top-app" ] && echo "$_p" > "$CPUSET_ROOT/top-app/cgroup.procs"
    [ -d "$CPUCTL_ROOT/top-app" ] && echo "$_p" > "$CPUCTL_ROOT/top-app/cgroup.procs"
    [ -d "$BLKIO_ROOT/antigem_bg" ] && blkio_default "$_p"
    rd "/proc/$_p/oom_score_adj" && [ "$R" -eq 300 ] && echo 0 > "/proc/$_p/oom_score_adj"
    [ "$_undo" = "1" ] && undo_old_nice "$_p"
    _cnt=$((_cnt + 1))
  done
  rm -f "$OLD_NICE_FLAG"
  stock_params
  write_state
  log_msg "trả về mặc định: $_cnt tiến trình"
}

# ------------------------------------------------------------------------------
# Gradle/Kotlin daemon còn giữ RAM sau khi build xong
# ------------------------------------------------------------------------------
# -> GR_PIDS, GR_CLIENT=1 nếu đang có lệnh build chạy (lệnh gradle sống suốt thời gian build)
find_gradle() {
  GR_PIDS=""; GR_CLIENT=0
  members
  for _g in $MEMBERS; do
    rd "/proc/$_g/comm" && [ "$R" = "java" ] || continue
    case "$(tr '\0' ' ' < "/proc/$_g/cmdline")" in
      *GradleDaemon*|*KotlinCompileDaemon*) GR_PIDS="$GR_PIDS $_g" ;;
      *gradle-wrapper.jar*|*GradleWrapperMain*|*GradleMain*|*gradle-cli-main*) GR_CLIENT=1 ;;
    esac
  done
}

# Nút "Dọn Gradle": chỉ dừng daemon đang rảnh, không đụng bản build đang chạy
cmd_reap() {
  detect_cgroups
  find_gradle
  _was=""
  for _g in $GR_PIDS; do ticks "$_g"; _was="$_was $_g:$TK"; done
  [ -n "$_was" ] && [ "$GR_CLIENT" = "0" ] && sleep 2
  _killed=0; _busy=0; _kb=0
  for _e in $_was; do
    _g="${_e%%:*}"
    ticks "$_g" || continue
    if [ "$GR_CLIENT" = "1" ] || [ $((TK - ${_e#*:})) -gt 20 ]; then _busy=$((_busy + 1)); continue; fi
    _mem="$(awk '/^VmRSS:|^VmSwap:/{s+=$2} END{print s+0}' "/proc/$_g/status")"
    kill "$_g" && { _killed=$((_killed + 1)); _kb=$((_kb + _mem)); }
  done
  log_msg "dọn Gradle: dừng $_killed, đang build giữ lại $_busy, trả lại $((_kb / 1024)) MB (RAM+swap)"
  echo "KILLED=$_killed"; echo "BUSY=$_busy"; echo "FREED_MB=$((_kb / 1024))"
}

# Tự dọn (daemon gọi mỗi lần quét): dừng khi không có lệnh build và CPU < 2% liên tục đủ REAP_IDLE_MIN phút
auto_reap() {
  find_gradle
  _tab=""
  for _g in $GR_PIDS; do
    ticks "$_g" || continue
    _e="${GR_TAB#* $_g:}"
    if [ "$_e" = "$GR_TAB" ]; then
      _since="$NOW"
    else
      _e="${_e%% *}"; _since="${_e#*:}"
      { [ "$GR_CLIENT" = "1" ] || [ $((TK - ${_e%%:*})) -gt $(((NOW - GR_LAST) * 2 + 5)) ]; } && _since="$NOW"
    fi
    if [ $((NOW - _since)) -ge $((REAP_IDLE_MIN * 60)) ]; then
      kill "$_g"; log_msg "tự dọn: dừng Gradle/Kotlin daemon $_g, đã rảnh $(((NOW - _since) / 60)) phút"
    else
      _tab="$_tab $_g:$TK:$_since"
    fi
  done
  GR_TAB="$_tab "; GR_LAST="$NOW"
}

# ------------------------------------------------------------------------------
# Daemon
# ------------------------------------------------------------------------------
is_screen_on() {
  for _bl in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
    rd "$_bl" || continue
    [ "$R" -gt 0 ]; return
  done
  return 0
}

# -> $DPID
daemon_is_running() {
  rd "$PID_FILE" || return 1
  DPID="$R"
  case "$DPID" in *[!0-9]*) return 1 ;; esac
  [ -r "/proc/$DPID/cmdline" ] || return 1
  case "$(tr '\0' ' ' < "/proc/$DPID/cmdline")" in *antigemsmooth*_daemon*) return 0 ;; esac
  return 1
}

stop_daemon() {
  if daemon_is_running; then
    kill "$DPID"; sleep 1
    [ -d "/proc/$DPID" ] && kill -9 "$DPID"
    log_msg "daemon đã dừng"
  fi
  boost_off   # daemon tự trả lại khi dừng; đây là phòng khi nó bị tắt đột ngột
  rm -f "$PID_FILE"
}

spawn_daemon() {
  if command -v setsid >/dev/null; then setsid sh "$0" _daemon </dev/null >/dev/null 2>&1 &
  else nohup sh "$0" _daemon </dev/null >/dev/null 2>&1 &
  fi
}

# Bật từ WebUI thì daemon nằm trong nhóm tiến trình của app quản lý root: rời app vài giây là Android
# đóng băng cả nhóm, vuốt tắt app là giết cả nhóm. Chuyển ra nhóm gốc, giống ksud làm với service.sh.
leave_app_group() {
  for _root in /sys/fs/cgroup /acct /dev/cg2_bpf /dev/memcg/apps; do
    [ -e "$_root/cgroup.procs" ] && echo "$$" > "$_root/cgroup.procs"
  done
}

daemon_loop() {
  exec </dev/null >/dev/null 2>&1
  leave_app_group
  daemon_is_running && [ "$DPID" != "$$" ] && exit 0
  echo "$$" > "$PID_FILE"
  _sl=""
  trap '' HUP
  trap 'kill $_sl; boost_off; rd "$PID_FILE"; [ "$R" = "$$" ] && rm -f "$PID_FILE"; exit 0' TERM INT

  detect_cgroups; detect_topology; boost_off
  # Chính daemon cũng nằm trong nhóm nền của Android
  for _root in "$CPUSET_ROOT" "$CPUCTL_ROOT"; do
    [ -d "$_root/background" ] && echo "$$" > "$_root/background/cgroup.procs"
  done
  log_msg "daemon khởi động (pid=$$, ver=$MOD_VER)"

  TOTAL=0; GR_TAB=""; GR_LAST=0; BR_SEEN=""; BOOST_LAST=""; AWAY=0
  _applied=""; _next_scan=0
  while :; do
    rd "$PID_FILE"; [ "$R" = "$$" ] || exit 0   # đã có daemon khác thay thế
    load_config
    if is_off; then restore_stock; rm -f "$PID_FILE"; exit 0; fi

    now; resolve_params
    if [ "$PARAMS" != "$_applied" ]; then
      FB_DONE=""; apply_groups; sync_members; write_state
      _applied="$PARAMS"; _said=0
      log_msg "chế độ $PROFILE: điều khiển dùng nhân $BG_CPUS, lệnh nặng dùng nhân $HEAVY_CPUS và tối đa $HEAVY_UCLAMP% xung"
    fi

    sort_new; look_top_app
    if away_state; then
      apply_groups
      [ "$AWAY$_said" = "10" ] && [ "$PROFILE" != "smooth_build" ] && { _said=1; log_msg "rời AntiGem: lệnh nặng được dùng nhân $AWAY_CPUS và tối đa $AWAY_UCLAMP% xung, quay lại thì về mức của chế độ"; }
    fi
    is_screen_on && _on=1 || _on=0
    [ "$_on" = "1" ] && screen_boost   # tắt màn hình thì giữ nguyên, để mở khóa là có ngay
    if [ "$NOW" -ge "$_next_scan" ] || [ "$NEW_BR" = "1" ]; then
      apply_groups   # phòng khi hệ thống hoặc module khác đổi/xóa nhóm
      discover
      [ "$MOVED" -gt 0 ] && log_msg "đưa $MOVED tiến trình vào nhóm (tổng $TOTAL)"
      if [ -f "$OLD_NICE_FLAG" ] && [ "$CGROUP_CPUCTL_OK" = "1" ]; then
        members; for _p in $MEMBERS; do undo_old_nice "$_p"; done
        rm -f "$OLD_NICE_FLAG"
      fi
      [ "$AUTO_REAP_GRADLE" = "1" ] && auto_reap
      [ "$_on" = "1" ] && _next_scan=$((NOW + SCAN_SEC)) || _next_scan=$((NOW + SCAN_SEC * 4))
    fi

    if [ "$_on" = "0" ]; then _s=15; elif [ "$TOTAL" -eq 0 ]; then _s=5; else _s="$POLL_SEC"; fi
    sleep "$_s" & _sl=$!
    wait "$_sl"
  done
}

# Áp dụng cấu hình ngay (WebUI, nút Action, lúc khởi động)
apply_now() {
  load_config; detect_topology; detect_cgroups
  if is_off; then stop_daemon; restore_stock; return; fi
  BOOST_LAST=""
  daemon_is_running && [ -f "$STATE_FILE" ] && . "$STATE_FILE"
  look_top_app; away_state
  resolve_params; apply_groups; discover; sort_new; sync_members; write_state
  daemon_is_running || { spawn_daemon; sleep 1; }
}

# ------------------------------------------------------------------------------
# Trạng thái cho WebUI
# ------------------------------------------------------------------------------
# Dòng 1: SUM|core|heavy|cách_ly|rss|swap|số_gradle|MB_gradle|pid_app
# Dòng sau: PID|TIER|COMM|RSS_MB|NICE|CPUS|CPUSET|CPU|CÁCH_LY|SWAP_MB   (TIER: 9 app, 1 điều khiển, 2 nặng)
list_procs() {
  _ui="$(pidof ai.antigem)"; _ui="${_ui%% *}"; _f=""
  for _p in $_ui $(antigem_pids); do
    rd "/proc/$_p/comm" || continue
    _f="$_f /proc/$_p/status /proc/$_p/stat /proc/$_p/cgroup"
    [ "$R" = "java" ] && _f="$_f /proc/$_p/cmdline /proc/$_p/comm"
  done
  cat /dev/null $_f | tr '\0' ' ' | awk -v ui="$_ui" '
    function done_one(   tier, iso) {
      if (pid == "") return
      gsub(/[|<>&"]/, "_", name); gsub(/\047/, "_", name)
      if (pid == ui) { tier = 9; iso = 9 }
      else {
        iso = (cs ~ /^\/antigem_/ || cp ~ /^\/antigem_/) ? 1 : 0
        if (cs == "/antigem_heavy" || cp == "/antigem_heavy") tier = 2
        else if (iso || name ~ /^(agy_ide_bridge|agy|claude|opencode|codex|su)$/) tier = 1
        else tier = 2
        if (tier == 1) core++; else heavy++
        niso += iso; rss += r; swap += w
        if (gradle) { gn++; gm += r + w }
      }
      line[++n] = pid "|" tier "|" name "|" int(r / 1024) "|" ni "|" cpus "|" (cs == "" ? "/" : cs) "|" (cp == "" ? "/" : cp) "|" iso "|" int(w / 1024)
      pid = ""
    }
    /^Name:/ { done_one(); name = $0; sub(/^Name:[ \t]*/, "", name); r = w = ni = gradle = 0; cpus = "?"; cs = cp = ""; next }
    /^Pid:/ { pid = $2; next }
    /^VmRSS:/ { r = $2; next }
    /^VmSwap:/ { w = $2; next }
    /^Cpus_allowed_list:/ { cpus = $2; next }
    /^[0-9]+ \(/ { s = $0; sub(/^.*\) /, "", s); split(s, a, " "); ni = a[17]; next }
    /^[0-9]+:cpuset:/ { cs = $0; sub(/^[0-9]+:cpuset:/, "", cs); next }
    /^[0-9]+:cpu[,:]/ { cp = $0; sub(/^[0-9]+:[^:]*:/, "", cp); next }
    /GradleDaemon|KotlinCompileDaemon/ { gradle = 1 }
    END {
      done_one()
      printf "SUM|%d|%d|%d|%d|%d|%d|%d|%s\n", core, heavy, niso, rss / 1024, swap / 1024, gn, gm / 1024, (ui == "" ? 0 : ui)
      for (i = 1; i <= n; i++) print line[i]
    }'
}

cmd_status() {
  load_config; detect_topology; detect_cgroups; find_sensors; read_temps
  PROCS="$(list_procs)"
  _run=0; _dp=0; BOOST_LAST=""
  if is_off; then stock_params
  else
    resolve_params
    UI_RESERVED_CPUS="$(compute_ui_reserved "$BG_MASK")"
    CGROUP_CPUSET_OK=0; CGROUP_CPUCTL_OK=0; CGROUP_BLKIO_OK=0; CGROUP_UCLAMP_OK=0; CGROUP_QUOTA_OK=0
  fi
  if daemon_is_running; then _run=1; _dp="$DPID"; [ -f "$STATE_FILE" ] && . "$STATE_FILE"; fi
  _quota_sup=0; [ -n "$CPUCTL_ROOT" ] && [ -e "$CPUCTL_ROOT/antigem_heavy/cpu.cfs_quota_us" ] && _quota_sup=1

  _mt=0; _ma=0; _st=0; _sf=0
  while IFS=': ' read -r _k _v _; do
    case "$_k" in MemTotal) _mt="$_v" ;; MemAvailable) _ma="$_v" ;; SwapTotal) _st="$_v" ;; SwapFree) _sf="$_v"; break ;; esac
  done < /proc/meminfo

  _freqs=""; _i=0
  while [ "$_i" -lt "${NCPU:-8}" ]; do
    _d="/sys/devices/system/cpu/cpu$_i/cpufreq"
    rd "$_d/scaling_cur_freq"; _cf="${R:-0}"; rd "$_d/cpuinfo_max_freq"; _mf="${R:-1000}"
    _freqs="$_freqs${_freqs:+,}$_i:$((_cf / 1000))/$((_mf / 1000))"
    _i=$((_i + 1))
  done
  rd /sys/devices/soc0/machine; _soc="${R:-$(getprop ro.soc.model)}"
  rd /proc/sys/kernel/osrelease; _kver="$R"

  echo "MOD_VER=$MOD_VER"
  echo "DAEMON_RUNNING=$_run"; echo "DAEMON_PID=$_dp"
  echo "DEVICE=$(getprop ro.product.brand) $(getprop ro.product.model)"; echo "SOC=${_soc:-ARM64}"; echo "KERNEL=$_kver"
  echo "NCPU=$NCPU"
  for _k in $CFG_KEYS $STATE_KEYS; do eval "echo \"$_k=\$$_k\""; done
  echo "QUOTA_SUPPORTED=$_quota_sup"; echo "IO_SUPPORTED=$IO_SUPPORTED"
  echo "TEMP_BATT_10=$TEMP_BATT_10"; echo "TEMP_SKIN_C=$((TEMP_SKIN_10 / 10))"; echo "TEMP_CPU_C=$((TEMP_CPU_10 / 10))"
  echo "MEM_TOTAL_MB=$((_mt / 1024))"; echo "MEM_AVAIL_MB=$((_ma / 1024))"
  echo "SWAP_TOTAL_MB=$((_st / 1024))"; echo "SWAP_USED_MB=$(((_st - _sf) / 1024))"
  echo "CPU_FREQ_LIST=$_freqs"

  _old_ifs="$IFS"; IFS='|'; set -- ${PROCS%%
*}; IFS="$_old_ifs"
  echo "ANTIGEM_CORE_CNT=${2:-0}"; echo "ANTIGEM_HEAVY_CNT=${3:-0}"; echo "ANTIGEM_CHROOT_TOTAL=$((${2:-0} + ${3:-0}))"
  echo "ANTIGEM_ISOLATED_CNT=${4:-0}"; echo "ANTIGEM_RSS_MB=${5:-0}"; echo "ANTIGEM_SWAP_MB=${6:-0}"
  echo "GRADLE_CNT=${7:-0}"; echo "GRADLE_MB=${8:-0}"; echo "ANTIGEM_UI_PID=${9:-0}"
}

print_procs() {
  case "$PROCS" in *"
"*) echo "${PROCS#*
}" ;; esac
}

cmd_bundle() {
  cmd_status
  echo "===PROCS==="
  print_procs
  echo "===LOGS==="
  tail -n 60 "$LOG_FILE" || echo "(Chưa có nhật ký)"
}

# ------------------------------------------------------------------------------
# Lệnh từ WebUI / nút Action
# ------------------------------------------------------------------------------
cmd_set() {
  load_config
  case "$1" in
    ENABLED|UI_BOOST|AWAY_FAST|QUOTA_ENABLE|IO_ISOLATE|OOM_GUARD|AUTO_REAP_GRADLE)
      case "$2" in 0|1) ;; *) echo "ERR=INVALID_BOOL"; return 1 ;; esac ;;
    PROFILE)
      case "$2" in cool|balanced|smooth_build|stock) ;; *) echo "ERR=INVALID_PROFILE"; return 1 ;; esac ;;
    LANG_UI)
      case "$2" in auto|vi|en) ;; *) echo "ERR=INVALID_LANG"; return 1 ;; esac ;;
    CUSTOM_UCLAMP) [ "$2" = "0" ] || check_range "$2" 25 95 || return 1 ;;
    POLL_SEC)      check_range "$2" 2 15 || return 1 ;;
    REAP_IDLE_MIN) check_range "$2" 3 60 || return 1 ;;
    *) echo "ERR=UNKNOWN_KEY"; return 1 ;;
  esac
  eval "$1=\$2"
  save_config
  [ "$1" = "LANG_UI" ] || apply_now
  echo "OK=1"
}

check_range() {
  case "$1" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
  [ "$1" -ge "$2" ] && [ "$1" -le "$3" ] || { echo "ERR=RANGE"; return 1; }
}

cmd_quick_boost() {
  load_config
  [ "$ENABLED" = "1" ] || { ENABLED=1; save_config; }
  apply_now
  echo "============================================"
  echo "  AntiGem Smooth v$MOD_VER"
  echo "============================================"
  echo "- Chế độ đang áp dụng : $PROFILE"
  echo "- Nhân cho AntiGem    : điều khiển $BG_CPUS, lệnh nặng $HEAVY_CPUS (tối đa $HEAVY_UCLAMP% xung)"
  [ "$AWAY_FAST" = 1 ] && echo "- Khi rời AntiGem     : lệnh nặng $AWAY_CPUS (tối đa $AWAY_UCLAMP% xung)"
  echo "- Tăng tốc màn hình   : $([ "$UI_BOOST" = 1 ] && echo 'bật, tự chạy khi mở AntiGem' || echo 'tắt')"
  echo "- Nhân dành cho UI    : $UI_RESERVED_CPUS"
  echo "- Dịch vụ nền         : $(daemon_is_running && echo 'đang chạy' || echo 'đã dừng')"
  echo "============================================"
}

case "${1:-status}" in
  _daemon|start|stop|restart|apply|restore_stock|reap_daemons|quick_boost|status|procs|bundle|logs|clear_logs|set) exec 2>/dev/null ;;
  *)
    echo "Usage: $0 {start|stop|restart|apply|restore_stock|reap_daemons|quick_boost|status|procs|bundle|logs|clear_logs|set <K> <V>}"
    exit 1 ;;
esac
case "${1:-status}" in
  _daemon)       daemon_loop ;;
  start|apply)   apply_now ;;
  stop)          stop_daemon ;;
  restart)       stop_daemon; apply_now ;;
  restore_stock) stop_daemon; detect_topology; detect_cgroups; restore_stock ;;
  reap_daemons)  cmd_reap ;;
  quick_boost)   cmd_quick_boost ;;
  status)        cmd_status ;;
  procs)         PROCS="$(list_procs)"; print_procs ;;
  bundle)        cmd_bundle ;;
  logs)          tail -n 60 "$LOG_FILE" || echo "(Chưa có nhật ký)" ;;
  clear_logs)    : > "$LOG_FILE"; echo "OK=1" ;;
  set)           cmd_set "$2" "$3" ;;
esac
