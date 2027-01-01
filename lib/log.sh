#!/usr/bin/env bash
# Structured terminal logging, persistent trace logs, progress bar, and ERR trap.

LOG_FILE=""
LOG_USE_COLOR=0
_C_RST=""
_C_BOLD=""
_C_DIM=""
_C_RED=""
_C_GRN=""
_C_YLW=""
_C_BLU=""
_C_MAG=""
_C_CYN=""

log_init() {
  local log_dir="$1"
  local cmd="$2"
  mkdir -p -- "$log_dir"

  local ts
  printf -v ts '%(%Y%m%d-%H%M%S)T' -1
  LOG_FILE="${log_dir}/boxd-${cmd}-${ts}.log"
  : > "$LOG_FILE"

  # Prune oldest logs beyond 15 files
  local -a old_logs=()
  local f
  while IFS= read -r f; do
    old_logs+=("$f")
  done < <(ls -1t "${log_dir}"/boxd-*.log 2>/dev/null || true)

  if ((${#old_logs[@]} > 15)); then
    local i
    for ((i = 15; i < ${#old_logs[@]}; i++)); do
      rm -f -- "${old_logs[$i]}" 2>/dev/null || true
    done
  fi

  if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    LOG_USE_COLOR=1
    _C_RST=$'\033[0m'
    _C_BOLD=$'\033[1m'
    _C_DIM=$'\033[2m'
    _C_RED=$'\033[31m'
    _C_GRN=$'\033[32m'
    _C_YLW=$'\033[33m'
    _C_BLU=$'\033[34m'
    _C_MAG=$'\033[35m'
    _C_CYN=$'\033[36m'
  fi
}

_log_append() {
  local tag="$1"
  local msg="$2"
  [[ -n "$LOG_FILE" ]] || return 0
  local stamp
  printf -v stamp '%(%H:%M:%S)T' -1
  # Strip ANSI escape sequences before writing to plain-text log file
  local clean
  clean="$(printf '%s' "$msg" | sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g')"
  printf '%s %-7s %s\n' "$stamp" "$tag" "$clean" >> "$LOG_FILE"
}

_log_emit() {
  local level="$1"
  local color="$2"
  local fd="$3"
  local msg="$4"
  local tag="[${level}]"
  local prefix
  printf -v prefix '%s%s%-7s%s ' "$color" "$_C_BOLD" "$tag" "$_C_RST"
  if [[ "$fd" == "2" ]]; then
    printf '%s%s\n' "$prefix" "$msg" >&2
  else
    printf '%s%s\n' "$prefix" "$msg"
  fi
  _log_append "$tag" "$msg"
}

log_ok()    { _log_emit "ok"    "$_C_GRN" 1 "$1"; }
log_info()  { _log_emit "info"  "$_C_CYN" 1 "$1"; }
log_warn()  { _log_emit "warn"  "$_C_YLW" 1 "$1"; }
log_error() { _log_emit "error" "$_C_RED" 2 "$1"; }

log_step() {
  local msg="$1"
  printf '\n%s%s[step] %s%s%s%s\n' "$_C_BLU" "$_C_BOLD" "$_C_RST" "$_C_BOLD" "$msg" "$_C_RST"
  if [[ -n "$LOG_FILE" ]]; then
    local stamp
    printf -v stamp '%(%H:%M:%S)T' -1
    printf '\n%s [step]  %s\n' "$stamp" "$msg" >> "$LOG_FILE"
  fi
}

log_progress() {
  local cur="$1"
  local total="$2"
  local label="$3"
  local width=24
  if ((total < 1)); then
    total=1
  fi
  local pct=$(((cur * 100) / total))
  local filled=$(((cur * width) / total))
  local empty=$((width - filled))

  local bar="" i
  for ((i = 0; i < filled; i++)); do bar+="#"; done
  for ((i = 0; i < empty; i++)); do bar+="-"; done

  printf '%s[%s]%s %3d%% %s\n' "$_C_CYN" "$bar" "$_C_RST" "$pct" "$label"
  _log_append "[prog]" "$(printf '%3d%% %s' "$pct" "$label")"
}

die() {
  log_error "$1"
  if [[ -n "$LOG_FILE" ]]; then
    log_info "Execution log: $LOG_FILE"
  fi
  exit 1
}

_on_err() {
  local rc=$?
  local line="${1:-?}"
  local src="${2:-?}"
  local cmd="${BASH_COMMAND:-unknown}"
  log_error "Unexpected failure (exit ${rc}) at ${src##*/}:${line}: ${cmd}"
  if [[ -n "$LOG_FILE" ]]; then
    log_info "Full trace saved at: $LOG_FILE"
  fi
  exit "$rc"
}

log_enable_trap() {
  set -E
  trap '_on_err "${LINENO}" "${BASH_SOURCE[0]:-$0}"' ERR
}

highlight_stream() {
  if ((LOG_USE_COLOR == 0)); then
    cat
    return
  fi
  awk '
    {
      if ($0 ~ /(ERROR|ERR|FATAL|FAIL|failed|<X>)/) {
        printf "\033[31m%s\033[0m\n", $0
      } else if ($0 ~ /(WARN|warning|<W>|timeout|refused)/) {
        printf "\033[33m%s\033[0m\n", $0
      } else if ($0 ~ /(listening|Started|Connected|Authenticated|status=200)/) {
        printf "\033[32m%s\033[0m\n", $0
      } else if ($0 ~ /(INF|INFO|Starting)/) {
        printf "\033[36m%s\033[0m\n", $0
      } else {
        printf "\033[2m%s\033[0m\n", $0
      }
      fflush()
    }
  '
}
