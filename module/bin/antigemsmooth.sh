#!/system/bin/sh
# ==============================================================================
# antigemsmooth.sh — Core Engine & Daemon for AntiGem Smooth & Cool Guard
# Author: @huyzxr
# Supports: SukiSU Nova / SukiSU Ultra / KernelSU / KernelSU Next / APatch / Magisk
# Strict POSIX sh / Android mksh / BusyBox ash compatible
# ==============================================================================

MOD_VER="1.2.0"
TOPO_VER="2"
THERM_MAP_VER="2"

DATA_DIR="/data/adb/antigem_smooth"
CFG="$DATA_DIR/config.conf"
PID_FILE="$DATA_DIR/daemon.pid"
LOG_FILE="$DATA_DIR/antigemsmooth.log"
THERM_MAP="$DATA_DIR/thermal_map.conf"
TOPO_CACHE="$DATA_DIR/topology.conf"
STATE_FILE="$DATA_DIR/runtime_state.conf"
LOCK_DIR="$DATA_DIR/.apply.lock"

PATH="/data/adb/ksu/bin:/data/adb/ap/bin:/data/adb/magisk:/sbin:/system/bin:/system/xbin:/vendor/bin:$PATH"
export PATH

mkdir -p "$DATA_DIR" 2>/dev/null

# ------------------------------------------------------------------------------
# Logging (xoay vòng tự động để file log không bao giờ phình to)
# ------------------------------------------------------------------------------
log_msg() {
  _ts="$(date '+%H:%M:%S' 2>/dev/null || echo '00:00:00')"
  if [ -f "$LOG_FILE" ]; then
    _sz="$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)"
    if [ "${_sz:-0}" -gt 40960 ] 2>/dev/null; then
      tail -n 120 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv "${LOG_FILE}.tmp" "$LOG_FILE" 2>/dev/null
    fi
  fi
  printf '[%s] %s\n' "$_ts" "$*" >> "$LOG_FILE" 2>/dev/null
}

# ------------------------------------------------------------------------------
# Khóa đơn giản bằng mkdir (chống xung đột khi WebUI và daemon cùng apply)
# ------------------------------------------------------------------------------
acquire_lock() {
  _tries=0
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    _tries=$((_tries + 1))
    # Tự thu hồi khóa treo nếu chủ khóa không còn tồn tại
    if [ -f "$LOCK_DIR/pid" ]; then
      _lpid="$(tr -d ' \n\r' < "$LOCK_DIR/pid" 2>/dev/null)"
      case "$_lpid" in
        ''|*[!0-9]*) rm -rf "$LOCK_DIR" 2>/dev/null ;;
        *) [ -d "/proc/$_lpid" ] || rm -rf "$LOCK_DIR" 2>/dev/null ;;
      esac
    elif [ "$_tries" -ge 10 ]; then
      rm -rf "$LOCK_DIR" 2>/dev/null
    fi
    [ "$_tries" -ge 25 ] && return 1
    sleep 1
  done
  printf '%s\n' "$$" > "$LOCK_DIR/pid" 2>/dev/null
  return 0
}

release_lock() {
  rm -rf "$LOCK_DIR" 2>/dev/null
}

# ------------------------------------------------------------------------------
# Cấu hình mặc định & nạp config.conf
# ------------------------------------------------------------------------------
load_config() {
  ENABLED=1
  PROFILE="balanced"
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
  LANG_UI="auto"

  [ -f "$CFG" ] || return 0
  while IFS='=' read -r _k _v; do
    case "$_k" in
      ''|'#'*) continue ;;
    esac
    _v="$(printf '%s' "$_v" | tr -d '\r\n ')"
    case "$_k" in
      ENABLED)          ENABLED="$_v" ;;
      PROFILE)          PROFILE="$_v" ;;
      THERMAL_GUARD)    THERMAL_GUARD="$_v" ;;
      THERM_BATT_C)     THERM_BATT_C="$_v" ;;
      THERM_SKIN_C)     THERM_SKIN_C="$_v" ;;
      THERM_CPU_C)      THERM_CPU_C="$_v" ;;
      CUSTOM_UCLAMP)    CUSTOM_UCLAMP="$_v" ;;
      QUOTA_ENABLE)     QUOTA_ENABLE="$_v" ;;
      IO_ISOLATE)       IO_ISOLATE="$_v" ;;
      OOM_GUARD)        OOM_GUARD="$_v" ;;
      PROTECT_UI)       PROTECT_UI="$_v" ;;
      AUTO_REAP_GRADLE) AUTO_REAP_GRADLE="$_v" ;;
      REAP_IDLE_MIN)    REAP_IDLE_MIN="$_v" ;;
      POLL_SEC)         POLL_SEC="$_v" ;;
      LANG_UI)          LANG_UI="$_v" ;;
    esac
  done < "$CFG"

  case "$PROFILE" in
    cool|balanced|smooth_build|stock) ;;
    *) PROFILE="balanced" ;;
  esac
  case "$POLL_SEC" in ''|*[!0-9]*) POLL_SEC=3 ;; esac
  [ "$POLL_SEC" -lt 2 ] && POLL_SEC=2
  [ "$POLL_SEC" -gt 15 ] && POLL_SEC=15
}

save_config() {
  cat <<EOF > "${CFG}.tmp.$$"
ENABLED=$ENABLED
PROFILE=$PROFILE
THERMAL_GUARD=$THERMAL_GUARD
THERM_BATT_C=$THERM_BATT_C
THERM_SKIN_C=$THERM_SKIN_C
THERM_CPU_C=$THERM_CPU_C
CUSTOM_UCLAMP=$CUSTOM_UCLAMP
QUOTA_ENABLE=$QUOTA_ENABLE
IO_ISOLATE=$IO_ISOLATE
OOM_GUARD=$OOM_GUARD
PROTECT_UI=$PROTECT_UI
AUTO_REAP_GRADLE=$AUTO_REAP_GRADLE
REAP_IDLE_MIN=$REAP_IDLE_MIN
POLL_SEC=$POLL_SEC
LANG_UI=$LANG_UI
CFG_VER=2
EOF
  mv "${CFG}.tmp.$$" "$CFG" 2>/dev/null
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
# Tự nhận diện kiến trúc nhân CPU (Little / Mid / Prime) cho mọi máy Android
# ------------------------------------------------------------------------------
detect_topology() {
  if [ -f "$TOPO_CACHE" ]; then
    _tv=""
    . "$TOPO_CACHE"
    if [ "${_tv:-}" = "$TOPO_VER" ] && [ "${NCPU:-0}" -gt 0 ] 2>/dev/null; then
      return 0
    fi
  fi

  _pairs=""
  NCPU=0
  _min_f=99999999
  _max_f=0

  for _idx in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    _dir="/sys/devices/system/cpu/cpu$_idx"
    [ -d "$_dir" ] || continue
    NCPU=$((NCPU + 1))
    _f="$(cat "$_dir/cpufreq/cpuinfo_max_freq" 2>/dev/null)"
    [ -z "$_f" ] && _f="$(cat "$_dir/cpu_capacity" 2>/dev/null)"
    [ -z "$_f" ] && _f=1000000
    [ "$_f" -gt 10000 ] 2>/dev/null && _f=$((_f / 1000))
    [ "$_f" -lt "$_min_f" ] && _min_f="$_f"
    [ "$_f" -gt "$_max_f" ] && _max_f="$_f"
    _pairs="${_pairs}${_f}:${_idx}
"
  done

  [ "$NCPU" -eq 0 ] && NCPU=4

  _sorted_idx="$(printf '%s' "$_pairs" | sed '/^$/d' | sort -t: -k1,1n -k2,2n | cut -d: -f2 | tr '\n' ' ')"
  _little_list=""; _mid_list=""; _prime_list=""
  _little_cnt=0

  for _line in $(printf '%s' "$_pairs" | sed '/^$/d' | sort -t: -k2,2n); do
    _f="${_line%%:*}"
    _id="${_line##*:}"
    if [ "$_min_f" -eq "$_max_f" ]; then
      if [ "$_little_cnt" -lt $((NCPU / 2)) ]; then
        _little_list="$_little_list $_id"; _little_cnt=$((_little_cnt + 1))
      else
        _prime_list="$_prime_list $_id"
      fi
    elif [ "$_f" -eq "$_min_f" ]; then
      _little_list="$_little_list $_id"; _little_cnt=$((_little_cnt + 1))
    elif [ "$_f" -eq "$_max_f" ]; then
      _prime_list="$_prime_list $_id"
    else
      _mid_list="$_mid_list $_id"
    fi
  done

  if [ "$NCPU" -ge 8 ]; then
    _n_cool_bg=$((NCPU - 3)); _n_cool_hv=$((NCPU - 4))
    _n_bal_bg=$((NCPU - 2));  _n_bal_hv=$((NCPU - 3))
    _n_fast_bg=$((NCPU - 1)); _n_fast_hv=$((NCPU - 2))
    [ "$_n_cool_hv" -lt "$_little_cnt" ] && _n_cool_hv="$_little_cnt"
    [ "$_n_cool_bg" -le "$_n_cool_hv" ] && _n_cool_bg=$((_n_cool_hv + 1))
    [ "$_n_bal_hv" -lt "$_little_cnt" ] && _n_bal_hv="$_little_cnt"
  elif [ "$NCPU" -ge 6 ]; then
    _n_cool_bg=3; _n_cool_hv=2
    _n_bal_bg=4;  _n_bal_hv=3
    _n_fast_bg=5; _n_fast_hv=4
  else
    _n_cool_bg=2; _n_cool_hv=1
    _n_bal_bg=2;  _n_bal_hv=2
    _n_fast_bg=3; _n_fast_hv=2
  fi

  _cool_bg_ids="$(take_first_n_sorted "$_n_cool_bg" $_sorted_idx)"
  _cool_hv_ids="$(take_first_n_sorted "$_n_cool_hv" $_sorted_idx)"
  _bal_bg_ids="$(take_first_n_sorted "$_n_bal_bg" $_sorted_idx)"
  _bal_hv_ids="$(take_first_n_sorted "$_n_bal_hv" $_sorted_idx)"
  _fast_bg_ids="$(take_first_n_sorted "$_n_fast_bg" $_sorted_idx)"
  _fast_hv_ids="$(take_first_n_sorted "$_n_fast_hv" $_sorted_idx)"
  _all_ids="$(take_first_n_sorted "$NCPU" $_sorted_idx)"

  LITTLE_CPUS="$(cpus_to_range $_little_list)"
  MID_CPUS="$(cpus_to_range $_mid_list)"
  PRIME_CPUS="$(cpus_to_range $_prime_list)"
  ALL_CPUS="$(cpus_to_range $_all_ids)"

  COOL_BG_CPUS="$(cpus_to_range $_cool_bg_ids)"; COOL_HV_CPUS="$(cpus_to_range $_cool_hv_ids)"
  COOL_BG_MASK="$(cpus_to_hexmask $_cool_bg_ids)"; COOL_HV_MASK="$(cpus_to_hexmask $_cool_hv_ids)"

  BAL_BG_CPUS="$(cpus_to_range $_bal_bg_ids)"; BAL_HV_CPUS="$(cpus_to_range $_bal_hv_ids)"
  BAL_BG_MASK="$(cpus_to_hexmask $_bal_bg_ids)"; BAL_HV_MASK="$(cpus_to_hexmask $_bal_hv_ids)"

  FAST_BG_CPUS="$(cpus_to_range $_fast_bg_ids)"; FAST_HV_CPUS="$(cpus_to_range $_fast_hv_ids)"
  FAST_BG_MASK="$(cpus_to_hexmask $_fast_bg_ids)"; FAST_HV_MASK="$(cpus_to_hexmask $_fast_hv_ids)"

  LITTLE_MASK="$(cpus_to_hexmask $_little_list)"
  ALL_MASK="$(cpus_to_hexmask $_all_ids)"

  cat <<EOF > "${TOPO_CACHE}.tmp.$$"
_tv="$TOPO_VER"
NCPU=$NCPU
LITTLE_CPUS="$LITTLE_CPUS"
MID_CPUS="$MID_CPUS"
PRIME_CPUS="$PRIME_CPUS"
ALL_CPUS="$ALL_CPUS"
COOL_BG_CPUS="$COOL_BG_CPUS"
COOL_HV_CPUS="$COOL_HV_CPUS"
COOL_BG_MASK="$COOL_BG_MASK"
COOL_HV_MASK="$COOL_HV_MASK"
BAL_BG_CPUS="$BAL_BG_CPUS"
BAL_HV_CPUS="$BAL_HV_CPUS"
BAL_BG_MASK="$BAL_BG_MASK"
BAL_HV_MASK="$BAL_HV_MASK"
FAST_BG_CPUS="$FAST_BG_CPUS"
FAST_HV_CPUS="$FAST_HV_CPUS"
FAST_BG_MASK="$FAST_BG_MASK"
FAST_HV_MASK="$FAST_HV_MASK"
LITTLE_MASK="$LITTLE_MASK"
ALL_MASK="$ALL_MASK"
EOF
  mv "${TOPO_CACHE}.tmp.$$" "$TOPO_CACHE" 2>/dev/null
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
# Phát hiện cảm biến nhiệt (có versioning cache để nâng cấp tự cập nhật zone)
# ------------------------------------------------------------------------------
init_thermal_map() {
  if [ -f "$THERM_MAP" ]; then
    _tmv=""
    . "$THERM_MAP"
    [ "${_tmv:-}" = "$THERM_MAP_VER" ] && return 0
  fi

  TZ_SKIN=""
  TZ_CPU=""
  _skin_prio=99
  _cpu_prio=99

  for _tz in /sys/class/thermal/thermal_zone*; do
    [ -r "$_tz/type" ] && [ -r "$_tz/temp" ] || continue
    _t="$(cat "$_tz/type" 2>/dev/null)"
    case "$_t" in
      tz_shell)                _p=1 ;;
      shell_front|shell_back)  _p=2 ;;
      quiet_therm|quiet-therm) _p=3 ;;
      skin-therm*|skin_therm*) _p=4 ;;
      msm-skin-therm)          _p=5 ;;
      xo-therm*|xo_therm*)     _p=6 ;;
      *) _p=99 ;;
    esac
    if [ "$_p" -lt "$_skin_prio" ]; then
      _skin_prio="$_p"
      TZ_SKIN="$_tz/temp"
    fi

    case "$_t" in
      cpuss-0)                           _cp=1 ;;
      cpuss-1)                           _cp=2 ;;
      cpu-1-1-1|cpu-1-0-0)               _cp=3 ;;
      cpu-0-0-0|soc_thermal|soc-thermal) _cp=4 ;;
      mtktscpu|tsens_tz_sensor0|cpu_therm*) _cp=5 ;;
      *cpu*)                             _cp=8 ;;
      *) _cp=99 ;;
    esac
    if [ "$_cp" -lt "$_cpu_prio" ]; then
      _cpu_prio="$_cp"
      TZ_CPU="$_tz/temp"
    fi
  done

  cat <<EOF > "${THERM_MAP}.tmp.$$"
_tmv="$THERM_MAP_VER"
TZ_SKIN="$TZ_SKIN"
TZ_CPU="$TZ_CPU"
EOF
  mv "${THERM_MAP}.tmp.$$" "$THERM_MAP" 2>/dev/null
}

norm_temp_c() {
  _raw="$1"
  case "$_raw" in ''|*[!0-9-]*) printf '0'; return ;; esac
  if [ "$_raw" -lt 0 ]; then printf '0'
  elif [ "$_raw" -gt 1000 ]; then printf '%d' $((_raw / 1000))
  elif [ "$_raw" -gt 150 ]; then printf '%d' $((_raw / 10))
  else printf '%d' "$_raw"
  fi
}

read_temps() {
  init_thermal_map
  _braw="$(cat /sys/class/power_supply/battery/temp 2>/dev/null)"
  case "$_braw" in
    ''|*[!0-9]*) TEMP_BATT_10=0; TEMP_BATT_C=0 ;;
    *)
      if [ "$_braw" -gt 1000 ]; then TEMP_BATT_10=$((_braw / 100))
      elif [ "$_braw" -lt 100 ]; then TEMP_BATT_10=$((_braw * 10))
      else TEMP_BATT_10="$_braw"
      fi
      TEMP_BATT_C=$((TEMP_BATT_10 / 10))
      ;;
  esac

  if [ -n "$TZ_SKIN" ] && [ -r "$TZ_SKIN" ]; then
    TEMP_SKIN_C="$(norm_temp_c "$(cat "$TZ_SKIN" 2>/dev/null)")"
  else
    TEMP_SKIN_C="$TEMP_BATT_C"
  fi

  if [ -n "$TZ_CPU" ] && [ -r "$TZ_CPU" ]; then
    TEMP_CPU_C="$(norm_temp_c "$(cat "$TZ_CPU" 2>/dev/null)")"
  else
    TEMP_CPU_C=0
  fi
}

# ------------------------------------------------------------------------------
# Phát hiện điểm mount cgroup (cgroup v1 Android & v2)
# ------------------------------------------------------------------------------
detect_cgroups() {
  CPUSET_ROOT=""
  CPUCTL_ROOT=""
  BLKIO_ROOT=""
  CG2_ROOT=""

  [ -d /dev/cpuset ] && [ -e /dev/cpuset/cpus -o -e /dev/cpuset/cpuset.cpus ] && CPUSET_ROOT="/dev/cpuset"
  [ -d /dev/cpuctl ] && [ -e /dev/cpuctl/cgroup.procs ] && CPUCTL_ROOT="/dev/cpuctl"
  [ -d /dev/blkio ] && [ -e /dev/blkio/cgroup.procs ] && BLKIO_ROOT="/dev/blkio"
  [ -d /sys/fs/cgroup ] && [ -e /sys/fs/cgroup/cgroup.controllers ] && CG2_ROOT="/sys/fs/cgroup"

  if [ -z "$CPUSET_ROOT" ] || [ -z "$CPUCTL_ROOT" ] || [ -z "$BLKIO_ROOT" ]; then
    while read -r _dev _mp _fs _opts _; do
      if [ "$_fs" = "cgroup" ]; then
        case ",$_opts," in *,cpuset,*) [ -z "$CPUSET_ROOT" ] && CPUSET_ROOT="$_mp" ;; esac
        case ",$_opts," in *,cpu,*)    [ -z "$CPUCTL_ROOT" ] && CPUCTL_ROOT="$_mp" ;; esac
        case ",$_opts," in *,blkio,*)  [ -z "$BLKIO_ROOT" ]  && BLKIO_ROOT="$_mp" ;; esac
      elif [ "$_fs" = "cgroup2" ] && [ -z "$CG2_ROOT" ]; then
        CG2_ROOT="$_mp"
      fi
    done < /proc/mounts 2>/dev/null
  fi
}

# ------------------------------------------------------------------------------
# Tính thông số hiệu lực dựa trên Profile + Bảo vệ nhiệt (có Hysteresis)
# ------------------------------------------------------------------------------
resolve_profile_params() {
  _prev_therm="${1:-normal}"
  read_temps

  THERMAL_STATE="normal"
  if [ "$THERMAL_GUARD" = "1" ] && [ "$PROFILE" != "stock" ] && [ "$ENABLED" = "1" ]; then
    _hot_batt=$((THERM_BATT_C + 3))
    _hot_skin=$((THERM_SKIN_C + 3))
    _hot_cpu=$((THERM_CPU_C + 8))

    if [ "$TEMP_BATT_C" -ge "$_hot_batt" ] || [ "$TEMP_SKIN_C" -ge "$_hot_skin" ] || [ "$TEMP_CPU_C" -ge "$_hot_cpu" ]; then
      THERMAL_STATE="hot"
    elif [ "$TEMP_BATT_C" -ge "$THERM_BATT_C" ] || [ "$TEMP_SKIN_C" -ge "$THERM_SKIN_C" ] || [ "$TEMP_CPU_C" -ge "$THERM_CPU_C" ]; then
      THERMAL_STATE="warm"
    elif [ "$_prev_therm" = "hot" ]; then
      if [ "$TEMP_BATT_C" -ge "$THERM_BATT_C" ] || [ "$TEMP_SKIN_C" -ge "$THERM_SKIN_C" ] || [ "$TEMP_CPU_C" -ge "$THERM_CPU_C" ]; then
        THERMAL_STATE="warm"
      else
        THERMAL_STATE="normal"
      fi
    elif [ "$_prev_therm" = "warm" ]; then
      _rel_batt=$((THERM_BATT_C - 2))
      _rel_skin=$((THERM_SKIN_C - 2))
      _rel_cpu=$((THERM_CPU_C - 5))
      if [ "$TEMP_BATT_C" -ge "$_rel_batt" ] || [ "$TEMP_SKIN_C" -ge "$_rel_skin" ] || [ "$TEMP_CPU_C" -ge "$_rel_cpu" ]; then
        THERMAL_STATE="warm"
      else
        THERMAL_STATE="normal"
      fi
    fi
  fi

  EFFECTIVE_PROFILE="$PROFILE"
  if [ "$ENABLED" != "1" ] || [ "$PROFILE" = "stock" ]; then
    EFFECTIVE_PROFILE="stock"
  elif [ "$THERMAL_STATE" = "hot" ]; then
    EFFECTIVE_PROFILE="thermal_hot"
  elif [ "$THERMAL_STATE" = "warm" ]; then
    case "$PROFILE" in
      smooth_build) EFFECTIVE_PROFILE="balanced" ;;
      balanced)     EFFECTIVE_PROFILE="cool" ;;
      cool)         EFFECTIVE_PROFILE="thermal_hot" ;;
    esac
  fi

  case "$EFFECTIVE_PROFILE" in
    thermal_hot)
      BG_CPUS="$LITTLE_CPUS";      HEAVY_CPUS="$LITTLE_CPUS"
      BG_MASK="$LITTLE_MASK";      HEAVY_MASK="$LITTLE_MASK"
      BG_UCLAMP=36;                HEAVY_UCLAMP=28
      BG_SHARES=192;               HEAVY_SHARES=96
      BG_QUOTA=160000;             HEAVY_QUOTA=120000
      BG_NICE=10;                  HEAVY_NICE=16
      ;;
    cool)
      BG_CPUS="$COOL_BG_CPUS";     HEAVY_CPUS="$COOL_HV_CPUS"
      BG_MASK="$COOL_BG_MASK";     HEAVY_MASK="$COOL_HV_MASK"
      BG_UCLAMP=50;                HEAVY_UCLAMP=38
      BG_SHARES=256;               HEAVY_SHARES=128
      BG_QUOTA=260000;             HEAVY_QUOTA=180000
      BG_NICE=8;                   HEAVY_NICE=14
      ;;
    smooth_build)
      BG_CPUS="$FAST_BG_CPUS";     HEAVY_CPUS="$FAST_HV_CPUS"
      BG_MASK="$FAST_BG_MASK";     HEAVY_MASK="$FAST_HV_MASK"
      BG_UCLAMP=84;                HEAVY_UCLAMP=70
      BG_SHARES=512;               HEAVY_SHARES=256
      BG_QUOTA=540000;             HEAVY_QUOTA=400000
      BG_NICE=4;                   HEAVY_NICE=10
      ;;
    stock)
      BG_CPUS="$ALL_CPUS";         HEAVY_CPUS="$ALL_CPUS"
      BG_MASK="$ALL_MASK";         HEAVY_MASK="$ALL_MASK"
      BG_UCLAMP=100;               HEAVY_UCLAMP=100
      BG_SHARES=1024;              HEAVY_SHARES=1024
      BG_QUOTA=-1;                 HEAVY_QUOTA=-1
      BG_NICE=0;                   HEAVY_NICE=0
      ;;
    *) # balanced
      BG_CPUS="$BAL_BG_CPUS";      HEAVY_CPUS="$BAL_HV_CPUS"
      BG_MASK="$BAL_BG_MASK";      HEAVY_MASK="$BAL_HV_MASK"
      BG_UCLAMP=68;                HEAVY_UCLAMP=52
      BG_SHARES=384;               HEAVY_SHARES=192
      BG_QUOTA=380000;             HEAVY_QUOTA=260000
      BG_NICE=6;                   HEAVY_NICE=12
      ;;
  esac

  if [ "$EFFECTIVE_PROFILE" != "stock" ] && [ "$EFFECTIVE_PROFILE" != "thermal_hot" ]; then
    case "$CUSTOM_UCLAMP" in
      ''|*[!0-9]*) ;;
      *)
        if [ "$CUSTOM_UCLAMP" -ge 25 ] && [ "$CUSTOM_UCLAMP" -le 95 ]; then
          BG_UCLAMP="$CUSTOM_UCLAMP"
          HEAVY_UCLAMP=$((CUSTOM_UCLAMP - 14))
          [ "$HEAVY_UCLAMP" -lt 20 ] && HEAVY_UCLAMP=20
        fi
        ;;
    esac
  fi

  UI_RESERVED_CPUS="$(compute_ui_reserved "$BG_MASK")"
}

# ------------------------------------------------------------------------------
# Thiết lập cgroup antigem_bg & antigem_heavy (kiểm chứng ghi thành công thật)
# ------------------------------------------------------------------------------
write_if_exists() {
  [ -w "$2" ] && printf '%s\n' "$1" > "$2" 2>/dev/null
}

setup_cpuset_group() {
  _dir="$1"; _cpus="$2"
  mkdir -p "$_dir" 2>/dev/null || return 1
  _root_mems=""
  [ -r "$CPUSET_ROOT/mems" ] && _root_mems="$(cat "$CPUSET_ROOT/mems" 2>/dev/null)"
  [ -z "$_root_mems" ] && [ -r "$CPUSET_ROOT/cpuset.mems" ] && _root_mems="$(cat "$CPUSET_ROOT/cpuset.mems" 2>/dev/null)"
  [ -z "$_root_mems" ] && _root_mems="0"

  if [ -e "$_dir/mems" ]; then
    write_if_exists "$_root_mems" "$_dir/mems" || return 1
    write_if_exists "$_cpus" "$_dir/cpus" || return 1
    write_if_exists "1" "$_dir/sched_load_balance"
  elif [ -e "$_dir/cpuset.mems" ]; then
    write_if_exists "$_root_mems" "$_dir/cpuset.mems" || return 1
    write_if_exists "$_cpus" "$_dir/cpuset.cpus" || return 1
  else
    return 1
  fi
  return 0
}

setup_cpuctl_group() {
  _dir="$1"; _uclamp="$2"; _shares="$3"; _quota="$4"
  mkdir -p "$_dir" 2>/dev/null || return 1

  write_if_exists "0" "$_dir/cpu.uclamp.min"
  if [ -w "$_dir/cpu.uclamp.max" ]; then
    if [ "$_uclamp" -ge 100 ] 2>/dev/null; then
      printf 'max\n' > "$_dir/cpu.uclamp.max" 2>/dev/null && CGROUP_UCLAMP_OK=1
    else
      printf '%s\n' "$_uclamp" > "$_dir/cpu.uclamp.max" 2>/dev/null && CGROUP_UCLAMP_OK=1
    fi
  fi
  write_if_exists "0" "$_dir/cpu.uclamp.latency_sensitive"
  write_if_exists "$_shares" "$_dir/cpu.shares"

  if [ -w "$_dir/cpu.cfs_quota_us" ]; then
    if [ "$QUOTA_ENABLE" = "1" ] && [ "$_quota" -gt 0 ] 2>/dev/null; then
      write_if_exists "100000" "$_dir/cpu.cfs_period_us"
      printf '%s\n' "$_quota" > "$_dir/cpu.cfs_quota_us" 2>/dev/null && CGROUP_QUOTA_OK=1
    else
      printf '%s\n' "-1" > "$_dir/cpu.cfs_quota_us" 2>/dev/null
    fi
  fi
  return 0
}

setup_cgroups() {
  detect_cgroups
  CGROUP_CPUSET_OK=0
  CGROUP_CPUCTL_OK=0
  CGROUP_BLKIO_OK=0
  CGROUP_UCLAMP_OK=0
  CGROUP_QUOTA_OK=0

  CG_CPUSET_BG=""; CG_CPUSET_HV=""
  CG_CPUCTL_BG=""; CG_CPUCTL_HV=""
  CG_BLKIO_BG=""

  if [ -n "$CPUSET_ROOT" ]; then
    if setup_cpuset_group "$CPUSET_ROOT/antigem_bg" "$BG_CPUS"; then
      CG_CPUSET_BG="$CPUSET_ROOT/antigem_bg"
      CGROUP_CPUSET_OK=1
    elif [ -d "$CPUSET_ROOT/background" ]; then
      CG_CPUSET_BG="$CPUSET_ROOT/background"
      CGROUP_CPUSET_OK=1
    fi

    if setup_cpuset_group "$CPUSET_ROOT/antigem_heavy" "$HEAVY_CPUS"; then
      CG_CPUSET_HV="$CPUSET_ROOT/antigem_heavy"
    else
      CG_CPUSET_HV="$CG_CPUSET_BG"
    fi
  fi

  if [ -n "$CPUCTL_ROOT" ]; then
    if setup_cpuctl_group "$CPUCTL_ROOT/antigem_bg" "$BG_UCLAMP" "$BG_SHARES" "$BG_QUOTA"; then
      CG_CPUCTL_BG="$CPUCTL_ROOT/antigem_bg"
      CGROUP_CPUCTL_OK=1
    elif [ -d "$CPUCTL_ROOT/background" ]; then
      CG_CPUCTL_BG="$CPUCTL_ROOT/background"
      CGROUP_CPUCTL_OK=1
    fi

    if setup_cpuctl_group "$CPUCTL_ROOT/antigem_heavy" "$HEAVY_UCLAMP" "$HEAVY_SHARES" "$HEAVY_QUOTA"; then
      CG_CPUCTL_HV="$CPUCTL_ROOT/antigem_heavy"
    else
      CG_CPUCTL_HV="$CG_CPUCTL_BG"
    fi
  fi

  if [ -n "$BLKIO_ROOT" ] && [ "$IO_ISOLATE" = "1" ]; then
    if mkdir -p "$BLKIO_ROOT/antigem_bg" 2>/dev/null; then
      write_if_exists "100" "$BLKIO_ROOT/antigem_bg/blkio.weight"
      write_if_exists "100" "$BLKIO_ROOT/antigem_bg/blkio.bfq.weight"
      CG_BLKIO_BG="$BLKIO_ROOT/antigem_bg"
      CGROUP_BLKIO_OK=1
    elif [ -d "$BLKIO_ROOT/background" ]; then
      CG_BLKIO_BG="$BLKIO_ROOT/background"
      CGROUP_BLKIO_OK=1
    elif [ -d "$BLKIO_ROOT/normal" ]; then
      CG_BLKIO_BG="$BLKIO_ROOT/normal"
      CGROUP_BLKIO_OK=1
    fi
  fi
}

move_pid_to_cg() {
  _pid="$1"; _cgdir="$2"
  [ -n "$_cgdir" ] || return 0
  if [ -w "$_cgdir/cgroup.procs" ]; then
    printf '%s\n' "$_pid" > "$_cgdir/cgroup.procs" 2>/dev/null && return 0
  fi
  if [ -w "$_cgdir/tasks" ]; then
    for _t in "/proc/$_pid/task/"*; do
      _tid="${_t##*/}"
      case "$_tid" in ''|*[!0-9]*) continue ;; esac
      printf '%s\n' "$_tid" > "$_cgdir/tasks" 2>/dev/null
    done
  fi
}

# ------------------------------------------------------------------------------
# Đặt nice CHÍNH XÁC (tự phát hiện Toybox renice -n cộng dồn vs BusyBox tuyệt đối)
# ------------------------------------------------------------------------------
read_stat_nice() {
  _sf="$1"
  [ -r "$_sf" ] || return 1
  _s="$(cat "$_sf" 2>/dev/null)" || return 1
  _after="${_s##*) }"
  set -- $_after
  printf '%s' "${17:-0}"
}

detect_renice_mode() {
  [ -n "${RENICE_MODE:-}" ] && return 0
  _rh="$(renice --help 2>&1)"
  case "$_rh" in
    *INCREMENT*|*increment*|*add\ to*)
      RENICE_MODE="delta"
      return 0
      ;;
  esac
  # Tự kiểm nghiệm trong 1 subshell tạm (~1ms): gọi renice -n 2 hai lần và so sánh _n2 > _n1
  _probe="$(sh -c '
    renice -n -19 -p $$ >/dev/null 2>&1 || true
    renice -n 2 -p $$ >/dev/null 2>&1 || renice 2 $$ >/dev/null 2>&1
    _s1="$(cat /proc/$$/stat 2>/dev/null)"; _a1="${_s1##*) }"; set -- $_a1; _n1="${17:-0}"
    renice -n 2 -p $$ >/dev/null 2>&1 || renice 2 $$ >/dev/null 2>&1
    _s2="$(cat /proc/$$/stat 2>/dev/null)"; _a2="${_s2##*) }"; set -- $_a2; _n2="${17:-0}"
    printf "%s:%s" "$_n1" "$_n2"
  ' 2>/dev/null)"
  _p_n1="${_probe%%:*}"
  _p_n2="${_probe##*:}"
  if [ "${_p_n2:-0}" -gt "${_p_n1:-0}" ] 2>/dev/null; then
    RENICE_MODE="delta"
  else
    RENICE_MODE="abs"
  fi
}

set_nice_one_tid() {
  _pid="$1"; _tid="$2"; _target="$3"
  _cur="$(read_stat_nice "/proc/$_pid/task/$_tid/stat" 2>/dev/null)" || return 0
  case "$_cur" in ''|*[!0-9-]*) return 0 ;; esac
  [ "$_cur" -eq "$_target" ] 2>/dev/null && return 0

  if [ "$RENICE_MODE" = "delta" ]; then
    _delta=$((_target - _cur))
    renice -n "$_delta" -p "$_tid" >/dev/null 2>&1
  else
    renice -n "$_target" -p "$_tid" >/dev/null 2>&1 || renice "$_target" "$_tid" >/dev/null 2>&1
  fi
}

set_nice_all_threads() {
  _pid="$1"; _target="$2"
  detect_renice_mode
  for _t in "/proc/$_pid/task/"*; do
    _tid="${_t##*/}"
    case "$_tid" in ''|*[!0-9]*) continue ;; esac
    set_nice_one_tid "$_pid" "$_tid" "$_target"
  done
}

set_ionice_pid() {
  _pid="$1"; _cls="$2"; _lv="$3"
  command -v ionice >/dev/null 2>&1 || return 0
  if [ "$_cls" = "3" ]; then
    ionice -c 3 -p "$_pid" >/dev/null 2>&1 || ionice -c 2 -n 7 -p "$_pid" >/dev/null 2>&1
  else
    ionice -c "$_cls" -n "$_lv" -p "$_pid" >/dev/null 2>&1
  fi
}

set_taskset_pid() {
  _pid="$1"; _hexmask="$2"
  command -v taskset >/dev/null 2>&1 || return 0
  for _t in "/proc/$_pid/task/"*; do
    _tid="${_t##*/}"
    case "$_tid" in ''|*[!0-9]*) continue ;; esac
    taskset -p "$_hexmask" "$_tid" >/dev/null 2>&1
  done
}

# Đưa chính daemon của module vào cgroup nền để không bao giờ đứng trên nhân Prime/Big
isolate_self_daemon() {
  detect_cgroups
  if [ -n "$CPUSET_ROOT" ]; then
    if [ -d "$CPUSET_ROOT/background" ]; then
      move_pid_to_cg "$$" "$CPUSET_ROOT/background"
    elif [ -d "$CPUSET_ROOT/system-background" ]; then
      move_pid_to_cg "$$" "$CPUSET_ROOT/system-background"
    fi
  fi
  if [ -n "$CPUCTL_ROOT" ] && [ -d "$CPUCTL_ROOT/background" ]; then
    move_pid_to_cg "$$" "$CPUCTL_ROOT/background"
  fi
  if [ -n "$BLKIO_ROOT" ]; then
    if [ -d "$BLKIO_ROOT/background" ]; then
      move_pid_to_cg "$$" "$BLKIO_ROOT/background"
    elif [ -d "$BLKIO_ROOT/normal" ]; then
      move_pid_to_cg "$$" "$BLKIO_ROOT/normal"
    fi
  fi
  set_nice_all_threads "$$" 15
  set_ionice_pid "$$" 3 0
}

# ------------------------------------------------------------------------------
# Phân loại tiến trình AntiGem:
#   0 = không liên quan
#   9 = App UI Android ai.antigem (Tầng 0: BẢO VỆ tuyệt đối)
#   1 = Core chroot AntiGem (agy_ide_bridge, agy, claude, opencode, codex, su)
#   2 = Worker nặng trong chroot (java/Gradle, node, javac, clang, rg, git, python, bash...)
# ------------------------------------------------------------------------------
classify_pid() {
  _pid="$1"
  [ -r "/proc/$_pid/cmdline" ] || { printf '0'; return; }
  _cmd="$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null)"
  [ -z "$_cmd" ] && { printf '0'; return; }

  case "$_cmd" in
    *antigemsmooth*) printf '0'; return ;;
  esac

  _first="${_cmd%% *}"
  case "$_first" in
    ai.antigem|ai.antigem:*)
      printf '9'; return ;;
  esac

  _is_chroot=0
  _root="$(readlink "/proc/$_pid/root" 2>/dev/null)"
  case "$_root" in
    /data/local/antigem*|*/antigem/ubuntu*|*/antigem/rootfs*)
      _is_chroot=1 ;;
  esac

  if [ "$_is_chroot" -eq 0 ]; then
    case "$_cmd" in
      *agy_ide_bridge*|*/.antigem-exec*|*/opt/antigem/*|*antigravity-cli*|*/.antigem/run/bridge*)
        _is_chroot=1 ;;
    esac
  fi

  [ "$_is_chroot" -eq 0 ] && { printf '0'; return; }

  _comm="$(cat "/proc/$_pid/comm" 2>/dev/null)"
  case "$_comm" in
    agy_ide_bridge|agy|claude|opencode|codex|su|sshd|login)
      printf '1' ;;
    *)
      case "$_cmd" in
        *agy_ide_bridge*|*"/.local/bin/agy "*|*"/.local/bin/claude "*|*"/.opencode/bin/opencode "*|*"/.local/bin/codex "*)
          printf '1' ;;
        *)
          printf '2' ;;
      esac
      ;;
  esac
}

# ------------------------------------------------------------------------------
# Quét nhanh chỉ các PID liên quan AntiGem (~0.2s thay vì duyệt 1100+ PID)
# ------------------------------------------------------------------------------
list_candidate_pids() {
  (
    ls -ld /proc/[0-9]*/root 2>/dev/null | awk '
      /\/antigem|antigem\/ubuntu|antigem\/rootfs/ {
        if (split($0, a, "/proc/") > 1) {
          split(a[2], b, "/")
          if (b[1] ~ /^[0-9]+$/) print b[1]
        }
      }
    '
    { ps -A -o PID,ARGS 2>/dev/null || ps -eo pid,args 2>/dev/null || ps -w 2>/dev/null; } | awk '
      /antigemsmooth/ { next }
      $1 ~ /^[0-9]+$/ && (/[ \t]ai\.antigem([: \t]|$)/ || /agy_ide_bridge|\.antigem-exec|\/opt\/antigem\/|antigravity-cli|\.antigem\/run\/bridge/) {
        print $1
      }
    '
  ) | sort -nu
}

# ------------------------------------------------------------------------------
# Áp dụng cách ly một lần lên toàn bộ tiến trình AntiGem hiện hành
# ------------------------------------------------------------------------------
apply_once() {
  _force="${1:-0}"
  _prev_therm="${2:-normal}"

  acquire_lock || return 1
  load_config
  detect_topology
  resolve_profile_params "$_prev_therm"

  if [ "$EFFECTIVE_PROFILE" = "stock" ]; then
    restore_stock_internal
    release_lock
    return 0
  fi

  setup_cgroups
  detect_renice_mode

  _cnt_core=0
  _cnt_heavy=0
  _cnt_moved=0
  _ui_pid=""

  for _pid in $(list_candidate_pids); do
    [ "$_pid" = "1" ] || [ "$_pid" = "$$" ] && continue
    [ -d "/proc/$_pid" ] || continue

    _tier="$(classify_pid "$_pid")"
    [ "$_tier" = "0" ] && continue

    if [ "$_tier" = "9" ]; then
      _ui_pid="$_pid"
      if [ "$PROTECT_UI" = "1" ]; then
        _cg_ui="$(cat "/proc/$_pid/cgroup" 2>/dev/null)"
        case "$_cg_ui" in
          *antigem_bg*|*antigem_heavy*)
            [ -n "$CPUSET_ROOT" ] && [ -d "$CPUSET_ROOT/top-app" ] && move_pid_to_cg "$_pid" "$CPUSET_ROOT/top-app"
            [ -n "$CPUCTL_ROOT" ] && [ -d "$CPUCTL_ROOT/top-app" ] && move_pid_to_cg "$_pid" "$CPUCTL_ROOT/top-app"
            ;;
        esac
      fi
      continue
    fi

    if [ "$_tier" = "1" ]; then
      _cnt_core=$((_cnt_core + 1))
      _t_cpuset="$CG_CPUSET_BG"
      _t_cpuctl="$CG_CPUCTL_BG"
      _t_mask="$BG_MASK"
      _t_nice="$BG_NICE"
      _t_cgname="antigem_bg"
    else
      _cnt_heavy=$((_cnt_heavy + 1))
      _t_cpuset="$CG_CPUSET_HV"
      _t_cpuctl="$CG_CPUCTL_HV"
      _t_mask="$HEAVY_MASK"
      _t_nice="$HEAVY_NICE"
      _t_cgname="antigem_heavy"
    fi

    _cur_cg="$(cat "/proc/$_pid/cgroup" 2>/dev/null)"
    _cur_ni="$(read_stat_nice "/proc/$_pid/stat" 2>/dev/null || echo 0)"
    _need_move=0

    if [ "$_force" = "1" ]; then
      _need_move=1
    else
      if [ -n "$_t_cpuset" ]; then
        case "$_cur_cg" in *"cpuset:/$_t_cgname"*|*"cpuset:/background"*) ;; *) _need_move=1 ;; esac
      fi
      if [ -n "$_t_cpuctl" ]; then
        case "$_cur_cg" in *"cpu:/$_t_cgname"*|*"cpu:/background"*) ;; *) _need_move=1 ;; esac
      fi
      [ "${_cur_ni:-0}" -ne "$_t_nice" ] 2>/dev/null && _need_move=1
    fi

    [ "$_need_move" -eq 0 ] && continue
    _cnt_moved=$((_cnt_moved + 1))

    if [ -n "$_t_cpuset" ]; then
      move_pid_to_cg "$_pid" "$_t_cpuset"
    else
      set_taskset_pid "$_pid" "$_t_mask"
    fi

    [ -n "$_t_cpuctl" ] && move_pid_to_cg "$_pid" "$_t_cpuctl"

    if [ "$IO_ISOLATE" = "1" ]; then
      [ -n "$CG_BLKIO_BG" ] && move_pid_to_cg "$_pid" "$CG_BLKIO_BG"
      if [ "$_tier" = "2" ]; then
        set_ionice_pid "$_pid" 3 0
      else
        set_ionice_pid "$_pid" 2 6
      fi
    elif [ "$_force" = "1" ]; then
      # Hoàn nguyên I/O khi người dùng tắt IO_ISOLATE
      if [ -n "$BLKIO_ROOT" ]; then
        if [ -d "$BLKIO_ROOT/top" ]; then move_pid_to_cg "$_pid" "$BLKIO_ROOT/top"
        else move_pid_to_cg "$_pid" "$BLKIO_ROOT"
        fi
      fi
      set_ionice_pid "$_pid" 2 4
    fi

    set_nice_all_threads "$_pid" "$_t_nice"

    if [ "$_tier" = "2" ] && [ -w "/proc/$_pid/oom_score_adj" ]; then
      _cur_oom="$(cat "/proc/$_pid/oom_score_adj" 2>/dev/null || echo 0)"
      if [ "$OOM_GUARD" = "1" ]; then
        if [ "${_cur_oom:-0}" -lt 250 ] 2>/dev/null; then
          printf '300\n' > "/proc/$_pid/oom_score_adj" 2>/dev/null
        fi
      elif [ "$_force" = "1" ] && [ "${_cur_oom:-0}" -eq 300 ] 2>/dev/null; then
        printf '0\n' > "/proc/$_pid/oom_score_adj" 2>/dev/null
      fi
    fi
  done

  cat <<EOF > "${STATE_FILE}.tmp.$$"
EFFECTIVE_PROFILE="$EFFECTIVE_PROFILE"
THERMAL_STATE="$THERMAL_STATE"
BG_CPUS="$BG_CPUS"
HEAVY_CPUS="$HEAVY_CPUS"
UI_RESERVED_CPUS="$UI_RESERVED_CPUS"
BG_UCLAMP="$BG_UCLAMP"
HEAVY_UCLAMP="$HEAVY_UCLAMP"
BG_QUOTA="$BG_QUOTA"
HEAVY_QUOTA="$HEAVY_QUOTA"
BG_NICE="$BG_NICE"
HEAVY_NICE="$HEAVY_NICE"
CGROUP_CPUSET_OK="$CGROUP_CPUSET_OK"
CGROUP_CPUCTL_OK="$CGROUP_CPUCTL_OK"
CGROUP_BLKIO_OK="$CGROUP_BLKIO_OK"
CGROUP_UCLAMP_OK="$CGROUP_UCLAMP_OK"
CGROUP_QUOTA_OK="$CGROUP_QUOTA_OK"
LAST_CORE_CNT="$_cnt_core"
LAST_HEAVY_CNT="$_cnt_heavy"
LAST_UI_PID="$_ui_pid"
EOF
  mv "${STATE_FILE}.tmp.$$" "$STATE_FILE" 2>/dev/null

  if [ "$_cnt_moved" -gt 0 ] || [ "$_force" = "1" ]; then
    log_msg "apply profile=$EFFECTIVE_PROFILE therm=$THERMAL_STATE cpus=$BG_CPUS/$HEAVY_CPUS uclamp=$BG_UCLAMP/$HEAVY_UCLAMP nice=$BG_NICE/$HEAVY_NICE core=$_cnt_core heavy=$_cnt_heavy moved=$_cnt_moved"
  fi
  release_lock
}

# ------------------------------------------------------------------------------
# Trả tiến trình AntiGem về mặc định gốc (gồm cả nice=0, blkio, oom_score_adj)
# ------------------------------------------------------------------------------
restore_stock_internal() {
  detect_cgroups
  detect_topology
  detect_renice_mode
  _restored=0

  for _pid in $(list_candidate_pids); do
    [ "$_pid" = "1" ] || [ "$_pid" = "$$" ] && continue
    [ -d "/proc/$_pid" ] || continue
    _tier="$(classify_pid "$_pid")"
    [ "$_tier" = "1" ] || [ "$_tier" = "2" ] || continue

    [ -n "$CPUSET_ROOT" ] && [ -d "$CPUSET_ROOT/top-app" ] && move_pid_to_cg "$_pid" "$CPUSET_ROOT/top-app"
    [ -n "$CPUCTL_ROOT" ] && [ -d "$CPUCTL_ROOT/top-app" ] && move_pid_to_cg "$_pid" "$CPUCTL_ROOT/top-app"
    if [ -n "$BLKIO_ROOT" ]; then
      if [ -d "$BLKIO_ROOT/top" ]; then move_pid_to_cg "$_pid" "$BLKIO_ROOT/top"
      else move_pid_to_cg "$_pid" "$BLKIO_ROOT"
      fi
    fi
    set_nice_all_threads "$_pid" 0
    set_ionice_pid "$_pid" 2 4
    set_taskset_pid "$_pid" "$ALL_MASK"
    [ -w "/proc/$_pid/oom_score_adj" ] && printf '0\n' > "/proc/$_pid/oom_score_adj" 2>/dev/null
    _restored=$((_restored + 1))
  done

  cat <<EOF > "${STATE_FILE}.tmp.$$"
EFFECTIVE_PROFILE="stock"
THERMAL_STATE="normal"
BG_CPUS="$ALL_CPUS"
HEAVY_CPUS="$ALL_CPUS"
UI_RESERVED_CPUS="none"
BG_UCLAMP="100"
HEAVY_UCLAMP="100"
BG_QUOTA="-1"
HEAVY_QUOTA="-1"
BG_NICE="0"
HEAVY_NICE="0"
CGROUP_CPUSET_OK="0"
CGROUP_CPUCTL_OK="0"
CGROUP_BLKIO_OK="0"
CGROUP_UCLAMP_OK="0"
CGROUP_QUOTA_OK="0"
LAST_CORE_CNT="0"
LAST_HEAVY_CNT="0"
LAST_UI_PID=""
EOF
  mv "${STATE_FILE}.tmp.$$" "$STATE_FILE" 2>/dev/null
  log_msg "restore_stock: restored $_restored processes"
}

# ------------------------------------------------------------------------------
# Dọn GradleDaemon / KotlinCompileDaemon treo trong chroot AntiGem
# ------------------------------------------------------------------------------
reap_daemons() {
  _drop_cache=0
  [ "${1:-}" = "--drop-cache" ] && _drop_cache=1
  _killed=0
  _freed_kb=0

  for _pid in $(list_candidate_pids); do
    [ "$_pid" = "1" ] || [ "$_pid" = "$$" ] && continue
    [ -d "/proc/$_pid" ] || continue
    _tier="$(classify_pid "$_pid")"
    [ "$_tier" = "2" ] || continue

    _cmd="$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null)"
    case "$_cmd" in
      *GradleDaemon*|*KotlinCompileDaemon*)
        _rss="$(awk '/^VmRSS:/{print $2; exit}' "/proc/$_pid/status" 2>/dev/null || echo 0)"
        kill "$_pid" 2>/dev/null
        _killed=$((_killed + 1))
        _freed_kb=$((_freed_kb + ${_rss:-0}))
        ;;
    esac
  done

  if [ "$_drop_cache" -eq 1 ] && [ -w /proc/sys/vm/drop_caches ]; then
    sync 2>/dev/null
    printf '1\n' > /proc/sys/vm/drop_caches 2>/dev/null
  fi

  _freed_mb=$((_freed_kb / 1024))
  log_msg "reap_daemons: stopped=$_killed freed=${_freed_mb}MB drop_cache=$_drop_cache"
  printf 'KILLED=%d\nFREED_MB=%d\nDROP_CACHE=%d\n' "$_killed" "$_freed_mb" "$_drop_cache"
}

# ------------------------------------------------------------------------------
# Kiểm tra màn hình bật/tắt bằng sysfs (0 fork dumpsys)
# ------------------------------------------------------------------------------
is_screen_on() {
  for _bl in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
    [ -r "$_bl" ] || continue
    _val="$(cat "$_bl" 2>/dev/null)"
    case "$_val" in
      ''|*[!0-9]*) ;;
      *) [ "$_val" -gt 0 ] && return 0 || return 1 ;;
    esac
  done
  return 0
}

# ------------------------------------------------------------------------------
# Quản lý daemon siêu nhẹ
# ------------------------------------------------------------------------------
daemon_is_running() {
  [ -f "$PID_FILE" ] || return 1
  _dpid="$(tr -d ' \n\r' < "$PID_FILE" 2>/dev/null)"
  case "$_dpid" in ''|*[!0-9]*) return 1 ;; esac
  [ -d "/proc/$_dpid" ] || return 1
  case "$(tr '\0' ' ' < "/proc/$_dpid/cmdline" 2>/dev/null)" in
    *antigemsmooth*) return 0 ;;
  esac
  return 1
}

stop_daemon() {
  if [ -f "$PID_FILE" ]; then
    _dpid="$(tr -d ' \n\r' < "$PID_FILE" 2>/dev/null)"
    case "$_dpid" in
      ''|*[!0-9]*) ;;
      *)
        case "$(tr '\0' ' ' < "/proc/$_dpid/cmdline" 2>/dev/null)" in
          *antigemsmooth*)
            kill "$_dpid" 2>/dev/null
            sleep 1
            kill -9 "$_dpid" 2>/dev/null
            ;;
        esac
        ;;
    esac
    rm -f "$PID_FILE" 2>/dev/null
  fi
  log_msg "daemon stopped"
}

daemon_loop() {
  exec </dev/null >/dev/null 2>&1
  printf '%s\n' "$$" > "$PID_FILE"
  isolate_self_daemon
  log_msg "daemon started (pid=$$, ver=$MOD_VER, renice=$RENICE_MODE)"

  _cur_therm="normal"
  _last_eff=""
  _idle_gradle_sec=0
  _force_next=1

  trap '_force_next=0' USR1 HUP
  trap 'rm -f "$PID_FILE"; release_lock; log_msg "daemon exit"; exit 0' TERM INT

  while true; do
    load_config
    if [ "$ENABLED" != "1" ] || [ "$PROFILE" = "stock" ]; then
      acquire_lock && { restore_stock_internal; release_lock; }
      rm -f "$PID_FILE" 2>/dev/null
      exit 0
    fi

    detect_topology
    resolve_profile_params "$_cur_therm"

    if [ "$EFFECTIVE_PROFILE" != "$_last_eff" ] || [ "$THERMAL_STATE" != "$_cur_therm" ]; then
      _force_next=1
      if [ -n "$_last_eff" ] && [ "$THERMAL_STATE" != "$_cur_therm" ]; then
        log_msg "thermal shift: $_cur_therm -> $THERMAL_STATE (batt=${TEMP_BATT_C}C skin=${TEMP_SKIN_C}C cpu=${TEMP_CPU_C}C, eff=$EFFECTIVE_PROFILE)"
      fi
    fi

    apply_once "$_force_next" "$_cur_therm"
    _cur_therm="$THERMAL_STATE"
    _last_eff="$EFFECTIVE_PROFILE"
    _force_next=0

    _total_ch=0
    if [ -f "$STATE_FILE" ]; then
      . "$STATE_FILE"
      _total_ch=$(( ${LAST_CORE_CNT:-0} + ${LAST_HEAVY_CNT:-0} ))
    fi

    if [ "$_total_ch" -eq 0 ]; then
      _sleep_s=12
    elif is_screen_on; then
      _sleep_s="$POLL_SEC"
    else
      _sleep_s=8
    fi

    if [ "$AUTO_REAP_GRADLE" = "1" ] && [ "$_total_ch" -gt 0 ]; then
      _mem_tot=0; _mem_av=0
      while IFS=': ' read -r _mk _mv _; do
        case "$_mk" in
          MemTotal)     _mem_tot="$_mv" ;;
          MemAvailable) _mem_av="$_mv" ;;
        esac
      done < /proc/meminfo 2>/dev/null
      if [ "$_mem_tot" -gt 0 ] && [ $((_mem_av * 100 / _mem_tot)) -lt 25 ]; then
        _idle_gradle_sec=$((_idle_gradle_sec + _sleep_s))
        _lim_sec=$(( ${REAP_IDLE_MIN:-10} * 60 ))
        if [ "$_idle_gradle_sec" -ge "$_lim_sec" ]; then
          reap_daemons >/dev/null 2>&1
          _idle_gradle_sec=0
        fi
      else
        _idle_gradle_sec=0
      fi
    fi

    sleep "$_sleep_s"
  done
}

start_daemon() {
  load_config
  if [ "$ENABLED" != "1" ] || [ "$PROFILE" = "stock" ]; then
    stop_daemon
    acquire_lock && { restore_stock_internal; release_lock; }
    return 0
  fi

  if daemon_is_running; then
    apply_once 1
    _dpid="$(tr -d ' \n\r' < "$PID_FILE" 2>/dev/null)"
    kill -USR1 "$_dpid" 2>/dev/null
    return 0
  fi

  stop_daemon
  apply_once 1
  if command -v setsid >/dev/null 2>&1; then
    setsid sh "$0" _daemon </dev/null >/dev/null 2>&1 &
  else
    nohup sh "$0" _daemon </dev/null >/dev/null 2>&1 &
  fi
  sleep 1
}

# ------------------------------------------------------------------------------
# Thu thập dữ liệu tiến trình 1 lượt duy nhất (dùng chung cho status / procs / bundle)
# Format PROC_LINES: PID|TIER|COMM|RSS_MB|NICE|CPUS_ALLOWED|CG_CPUSET|CG_CPU|ISOLATED
# ------------------------------------------------------------------------------
collect_procs_once() {
  _ui_pid=""
  _core_cnt=0; _hv_cnt=0; _iso_cnt=0
  _rss_kb=0; _gr_cnt=0; _gr_kb=0
  _proc_lines=""

  for _pid in $(list_candidate_pids); do
    [ "$_pid" = "1" ] || [ "$_pid" = "$$" ] && continue
    [ -d "/proc/$_pid" ] || continue
    _tier="$(classify_pid "$_pid")"
    [ "$_tier" = "0" ] && continue

    _comm="$(cat "/proc/$_pid/comm" 2>/dev/null | tr '|' '_')"
    _ni="$(read_stat_nice "/proc/$_pid/stat" 2>/dev/null || echo 0)"
    _st_pair="$(awk '/^VmRSS:/{r=$2} /^Cpus_allowed_list:/{c=$2} END{printf "%d %s", r+0, (c==""?"?":c)}' "/proc/$_pid/status" 2>/dev/null)"
    _prss="${_st_pair%% *}"
    _cpus_al="${_st_pair#* }"
    [ -z "$_prss" ] && _prss=0

    _cg_pair="$(awk -F: '$2=="cpuset"{cs=$3} $2=="cpu"{cp=$3} END{printf "%s %s", (cs==""?"/":cs), (cp==""?"/":cp)}' "/proc/$_pid/cgroup" 2>/dev/null)"
    _cg_cs="${_cg_pair%% *}"
    _cg_cp="${_cg_pair#* }"

    if [ "$_tier" = "9" ]; then
      _ui_pid="$_pid"
      _iso=9
    else
      [ "$_tier" = "1" ] && _core_cnt=$((_core_cnt + 1)) || _hv_cnt=$((_hv_cnt + 1))
      _iso=0
      case "$_cg_cs $_cg_cp" in
        *antigem_bg*|*antigem_heavy*|*/background*)
          _iso=1
          _iso_cnt=$((_iso_cnt + 1))
          ;;
      esac
      _rss_kb=$((_rss_kb + _prss))
      if [ "$_tier" = "2" ]; then
        _pcmd="$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null)"
        case "$_pcmd" in
          *GradleDaemon*|*KotlinCompileDaemon*)
            _gr_cnt=$((_gr_cnt + 1))
            _gr_kb=$((_gr_kb + _prss))
            ;;
        esac
      fi
    fi

    _line="${_pid}|${_tier}|${_comm:-?}|$((_prss / 1024))|${_ni:-0}|${_cpus_al:-?}|${_cg_cs:-/}|${_cg_cp:-/}|${_iso}"
    _proc_lines="${_proc_lines}${_line}
"
  done
}

emit_status_kv() {
  load_config
  detect_topology
  _prev_th="normal"
  [ -f "$STATE_FILE" ] && . "$STATE_FILE" && _prev_th="${THERMAL_STATE:-normal}"
  resolve_profile_params "$_prev_th"

  _d_run=0; _d_pid=0
  if daemon_is_running; then
    _d_run=1
    _d_pid="$(tr -d ' \n\r' < "$PID_FILE" 2>/dev/null)"
  fi

  _brand="$(getprop ro.product.brand 2>/dev/null)"
  _model="$(getprop ro.product.model 2>/dev/null)"
  _soc="$(cat /sys/devices/soc0/machine 2>/dev/null || getprop ro.soc.model 2>/dev/null)"
  _kver="$(uname -r 2>/dev/null)"

  _mt=0; _ma=0; _st=0; _sf=0
  while IFS=': ' read -r _k _v _; do
    case "$_k" in
      MemTotal)     _mt="$_v" ;;
      MemAvailable) _ma="$_v" ;;
      SwapTotal)    _st="$_v" ;;
      SwapFree)     _sf="$_v" ;;
    esac
  done < /proc/meminfo 2>/dev/null

  _freqs=""
  _i=0
  while [ "$_i" -lt "${NCPU:-8}" ]; do
    _cf="$(cat "/sys/devices/system/cpu/cpu$_i/cpufreq/scaling_cur_freq" 2>/dev/null || echo 0)"
    _mf="$(cat "/sys/devices/system/cpu/cpu$_i/cpufreq/cpuinfo_max_freq" 2>/dev/null || echo 1)"
    _freqs="${_freqs:+${_freqs},}${_i}:$(( ${_cf:-0} / 1000 ))/$(( ${_mf:-1} / 1000 ))"
    _i=$((_i + 1))
  done

  _q_bg_pct=0; _q_hv_pct=0
  [ "${BG_QUOTA:-0}" -gt 0 ] 2>/dev/null && _q_bg_pct=$((BG_QUOTA / 1000))
  [ "${HEAVY_QUOTA:-0}" -gt 0 ] 2>/dev/null && _q_hv_pct=$((HEAVY_QUOTA / 1000))

  cat <<EOF
MOD_VER=$MOD_VER
DAEMON_RUNNING=$_d_run
DAEMON_PID=$_d_pid
ENABLED=$ENABLED
PROFILE=$PROFILE
EFFECTIVE_PROFILE=$EFFECTIVE_PROFILE
THERMAL_STATE=$THERMAL_STATE
DEVICE=${_brand:-Android} ${_model:-Phone}
SOC=${_soc:-ARM64}
KERNEL=${_kver:-unknown}
NCPU=$NCPU
LITTLE_CPUS=$LITTLE_CPUS
MID_CPUS=${MID_CPUS:-none}
PRIME_CPUS=${PRIME_CPUS:-none}
BG_CPUS=$BG_CPUS
HEAVY_CPUS=$HEAVY_CPUS
UI_RESERVED_CPUS=$UI_RESERVED_CPUS
BG_UCLAMP=$BG_UCLAMP
HEAVY_UCLAMP=$HEAVY_UCLAMP
BG_QUOTA_PCT=$_q_bg_pct
HEAVY_QUOTA_PCT=$_q_hv_pct
BG_NICE=$BG_NICE
HEAVY_NICE=$HEAVY_NICE
CGROUP_CPUSET_OK=${CGROUP_CPUSET_OK:-0}
CGROUP_CPUCTL_OK=${CGROUP_CPUCTL_OK:-0}
CGROUP_BLKIO_OK=${CGROUP_BLKIO_OK:-0}
CGROUP_UCLAMP_OK=${CGROUP_UCLAMP_OK:-0}
CGROUP_QUOTA_OK=${CGROUP_QUOTA_OK:-0}
TEMP_BATT_10=$TEMP_BATT_10
TEMP_SKIN_C=$TEMP_SKIN_C
TEMP_CPU_C=$TEMP_CPU_C
MEM_TOTAL_MB=$((_mt / 1024))
MEM_AVAIL_MB=$((_ma / 1024))
SWAP_TOTAL_MB=$((_st / 1024))
SWAP_USED_MB=$(( (_st - _sf) / 1024 ))
ANTIGEM_UI_PID=${_ui_pid:-0}
ANTIGEM_CHROOT_TOTAL=$((_core_cnt + _hv_cnt))
ANTIGEM_CORE_CNT=$_core_cnt
ANTIGEM_HEAVY_CNT=$_hv_cnt
ANTIGEM_ISOLATED_CNT=$_iso_cnt
ANTIGEM_RSS_MB=$((_rss_kb / 1024))
GRADLE_CNT=$_gr_cnt
GRADLE_RSS_MB=$((_gr_kb / 1024))
CPU_FREQ_LIST=$_freqs
THERMAL_GUARD=$THERMAL_GUARD
THERM_BATT_C=$THERM_BATT_C
THERM_SKIN_C=$THERM_SKIN_C
THERM_CPU_C=$THERM_CPU_C
CUSTOM_UCLAMP=$CUSTOM_UCLAMP
QUOTA_ENABLE=$QUOTA_ENABLE
IO_ISOLATE=$IO_ISOLATE
OOM_GUARD=$OOM_GUARD
PROTECT_UI=$PROTECT_UI
AUTO_REAP_GRADLE=$AUTO_REAP_GRADLE
REAP_IDLE_MIN=$REAP_IDLE_MIN
POLL_SEC=$POLL_SEC
LANG_UI=$LANG_UI
EOF
}

cmd_status() {
  collect_procs_once
  emit_status_kv
}

cmd_procs() {
  collect_procs_once
  printf '%s' "$_proc_lines"
}

cmd_bundle() {
  collect_procs_once
  emit_status_kv
  echo "===PROCS==="
  printf '%s' "$_proc_lines"
  echo "===LOGS==="
  tail -n 60 "$LOG_FILE" 2>/dev/null || echo "(Chua co nhat ky)"
}

# ------------------------------------------------------------------------------
# Cập nhật 1 khóa cấu hình từ WebUI (có kiểm tra đầu vào chặt chẽ)
# ------------------------------------------------------------------------------
cmd_set() {
  _key="$1"; _val="$2"
  load_config
  case "$_key" in
    ENABLED|THERMAL_GUARD|QUOTA_ENABLE|IO_ISOLATE|OOM_GUARD|PROTECT_UI|AUTO_REAP_GRADLE)
      case "$_val" in 0|1) ;; *) echo "ERR=INVALID_BOOL"; return 1 ;; esac
      eval "$_key=$_val"
      ;;
    PROFILE)
      case "$_val" in cool|balanced|smooth_build|stock) PROFILE="$_val" ;; *) echo "ERR=INVALID_PROFILE"; return 1 ;; esac
      ;;
    LANG_UI)
      case "$_val" in auto|vi|en) LANG_UI="$_val" ;; *) echo "ERR=INVALID_LANG"; return 1 ;; esac
      ;;
    THERM_BATT_C)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      [ "$_val" -ge 34 ] && [ "$_val" -le 48 ] || { echo "ERR=RANGE"; return 1; }
      THERM_BATT_C="$_val"
      ;;
    THERM_SKIN_C)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      [ "$_val" -ge 37 ] && [ "$_val" -le 56 ] || { echo "ERR=RANGE"; return 1; }
      THERM_SKIN_C="$_val"
      ;;
    THERM_CPU_C)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      [ "$_val" -ge 55 ] && [ "$_val" -le 90 ] || { echo "ERR=RANGE"; return 1; }
      THERM_CPU_C="$_val"
      ;;
    CUSTOM_UCLAMP)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      if [ "$_val" -eq 0 ] || { [ "$_val" -ge 25 ] && [ "$_val" -le 95 ]; }; then
        CUSTOM_UCLAMP="$_val"
      else
        echo "ERR=RANGE"; return 1
      fi
      ;;
    POLL_SEC)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      [ "$_val" -ge 2 ] && [ "$_val" -le 15 ] || { echo "ERR=RANGE"; return 1; }
      POLL_SEC="$_val"
      ;;
    REAP_IDLE_MIN)
      case "$_val" in ''|*[!0-9]*) echo "ERR=INVALID_NUM"; return 1 ;; esac
      [ "$_val" -ge 3 ] && [ "$_val" -le 60 ] || { echo "ERR=RANGE"; return 1; }
      REAP_IDLE_MIN="$_val"
      ;;
    *)
      echo "ERR=UNKNOWN_KEY"
      return 1
      ;;
  esac

  save_config
  if [ "$_key" != "LANG_UI" ]; then
    start_daemon
  fi
  echo "OK=1"
}

# ------------------------------------------------------------------------------
# Nút Action nhanh (SukiSU Nova / KernelSU / Magisk)
# ------------------------------------------------------------------------------
cmd_quick_boost() {
  echo "============================================"
  echo "  AntiGem Smooth & Cool Guard v$MOD_VER"
  echo "============================================"
  load_config
  if [ "$ENABLED" != "1" ]; then
    ENABLED=1
    save_config
  fi
  start_daemon

  read_temps
  [ -f "$STATE_FILE" ] && . "$STATE_FILE"
  echo "- Che do hieu luc : ${EFFECTIVE_PROFILE:-$PROFILE}"
  echo "- Trang thai nhiet: ${THERMAL_STATE:-normal} (Pin $((TEMP_BATT_10 / 10)).$((TEMP_BATT_10 % 10))C | Vo ${TEMP_SKIN_C}C | CPU ${TEMP_CPU_C}C)"
  echo "- CPU cho AntiGem : Core=${BG_CPUS:-?} | Heavy=${HEAVY_CPUS:-?}"
  echo "- CPU rieng cho UI: ${UI_RESERVED_CPUS:-?}"
  echo "- Gioi han uclamp : Core=${BG_UCLAMP:-?}% | Heavy=${HEAVY_UCLAMP:-?}%"
  echo "- Do uu tien nice : Core=+${BG_NICE:-?} | Heavy=+${HEAVY_NICE:-?}"
  echo "- Tien trinh chroot: Core=${LAST_CORE_CNT:-0} | Heavy=${LAST_HEAVY_CNT:-0}"
  echo "- Daemon bao ve   : $(daemon_is_running && echo 'DANG CHAY' || echo 'DA DUNG')"
  echo "- Tac gia / GitHub: @huyzxr · github.com/huyzxr/AntiGem-Smooth"
  echo "============================================"
  echo "Da ap dung xong! Mo WebUI de tuy chinh chi tiet."
}

# ------------------------------------------------------------------------------
# Điều phối lệnh chính
# ------------------------------------------------------------------------------
case "${1:-status}" in
  _daemon)        daemon_loop ;;
  start)          start_daemon ;;
  stop)           stop_daemon ;;
  restart)        stop_daemon; start_daemon ;;
  apply)          start_daemon ;;
  restore_stock)  stop_daemon; acquire_lock && { restore_stock_internal; release_lock; } ;;
  reap_daemons)   shift; reap_daemons "$@" ;;
  quick_boost)    cmd_quick_boost ;;
  status)         cmd_status ;;
  procs)          cmd_procs ;;
  bundle)         cmd_bundle ;;
  logs)           tail -n 60 "$LOG_FILE" 2>/dev/null || echo "(Chưa có nhật ký)" ;;
  clear_logs)     : > "$LOG_FILE" 2>/dev/null; echo "OK=1" ;;
  set)            cmd_set "$2" "$3" ;;
  *)
    echo "Usage: $0 {start|stop|restart|apply|restore_stock|reap_daemons|quick_boost|status|procs|bundle|logs|clear_logs|set <K> <V>}"
    exit 1
    ;;
esac
