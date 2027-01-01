#!/usr/bin/env bash
# Flicker-free pure-Bash ANSI alternate-screen dashboard driven dynamically by manifest.

_TUI_ACTIVE=0

_tui_enter() {
  _TUI_ACTIVE=1
  # Alt screen + hide cursor + disable line wrap (prevents scroll flicker)
  printf '\033[?1049h\033[?25l\033[?7l'
}

_tui_leave() {
  if ((_TUI_ACTIVE == 1)); then
    _TUI_ACTIVE=0
    printf '\033[?7h\033[?25h\033[?1049l\033[0m'
    stty echo icanon 2>/dev/null || true
  fi
}

_tui_pause() {
  printf '\n\033[2mPress Enter to return to TUI...\033[0m'
  IFS= read -r _ || true
}

_sys_stats_line() {
  local mem_s disk_s load_s
  mem_s="$(awk '
    /^MemTotal:/     { tot = int($2 / 1024) }
    /^MemAvailable:/ { avl = int($2 / 1024) }
    END {
      used = tot - avl
      if (used < 0) used = 0
      printf "%d/%d MiB used (%d MiB avail)", used, tot, avl
    }
  ' /proc/meminfo)"

  disk_s="$(df -kP / | awk '
    NR == 2 {
      tot = $2 / 1048576
      used = $3 / 1048576
      avail = $4 / 1048576
      gsub(/%/, "", $5)
      printf "%.1f/%.1fG (%s%%, %.1fG free)", used, tot, $5, avail
    }
  ')"

  load_s="$(awk '{ printf "%s %s %s", $1, $2, $3 }' /proc/loadavg)"
  printf 'RAM: %s | Disk: %s | Load: %s' "$mem_s" "$disk_s" "$load_s"
}

run_tui() {
  local repo_root="$1"
  [[ -t 0 && -t 1 ]] || die "TUI requires an interactive terminal (use 'boxd status' instead)"

  local host_name pub_ip ts_ip
  host_name="$(manifest_q '.host.name')"
  pub_ip="$(manifest_q '.host.public_ip')"
  ts_ip="$(manifest_q '.host.tailscale_ip')"

  local -a names=() kinds=() modes=() quads=() roles=() units=()
  local name kind mode quad role
  while IFS=$'\x1f' read -r name kind mode quad role; do
    names+=("$name")
    kinds+=("$kind")
    modes+=("$mode")
    quads+=("$quad")
    roles+=("$role")
    units+=("$(unit_name_for_svc "$name" "$kind" "$quad")")
  done < <(manifest_q '.services[] | [.name, .kind, .mode, (.quadlet // ""), .role] | join("\u001f")')

  local n_svc=${#names[@]}
  ((n_svc > 0)) || die "No services declared in manifest"

  trap '_tui_leave' EXIT INT TERM
  _tui_enter

  local sel=0 key="" seq="" rc=0
  local c_rst=$'\033[0m' c_bld=$'\033[1m' c_dim=$'\033[2m'
  local c_red=$'\033[31m' c_grn=$'\033[32m' c_ylw=$'\033[33m'
  local c_cyn=$'\033[36m' c_mag=$'\033[35m'

  while true; do
    local -A st_act=() st_mem=() st_tasks=()
    local u act sub_s mem tasks
    while IFS='|' read -r u act sub_s mem tasks; do
      st_act["$u"]="$act"
      st_mem["$u"]="$(fmt_bytes "$mem")"
      st_tasks["$u"]="$tasks"
    done < <(query_units_batch "${units[@]}")

    local stats_line
    stats_line="$(_sys_stats_line)"

    # Build the entire screen buffer before printing so updates are flicker-free
    local frame="" line=""
    frame+=$'\033[H'
    printf -v line '%s%s boxd :: %s (%s | ts %s)%s\033[K\n' \
      "$c_cyn" "$c_bld" "$host_name" "$pub_ip" "$ts_ip" "$c_rst"
    frame+="$line"
    printf -v line '%s %s%s\033[K\n\033[K\n' "$c_dim" "$stats_line" "$c_rst"
    frame+="$line"
    printf -v line '%s  %-16s %-10s %-11s %-8s %-6s %s%s\033[K\n' \
      "$c_bld" "SERVICE" "MODE" "STATE" "MEM" "TASKS" "ROLE" "$c_rst"
    frame+="$line"
    printf -v line '%s  ----------------------------------------------------------------------------%s\033[K\n' \
      "$c_dim" "$c_rst"
    frame+="$line"

    local i state_txt st_col marker name_fmt role_fmt
    for ((i = 0; i < n_svc; i++)); do
      u="${units[$i]}"
      act="${st_act[$u]:-unknown}"
      mem="${st_mem[$u]:--}"
      tasks="${st_tasks[$u]:--}"

      if [[ "${modes[$i]}" == "ondemand" && "$act" != "active" ]]; then
        state_txt="off(demand)"
      else
        state_txt="$act"
      fi

      if [[ "$act" == "active" ]]; then
        st_col="$c_grn"
      elif [[ "$act" == "failed" ]]; then
        st_col="${c_red}${c_bld}"
      elif [[ "${modes[$i]}" == "ondemand" ]]; then
        st_col="$c_dim"
      else
        st_col="$c_ylw"
      fi

      if ((i == sel)); then
        marker="> "
        name_fmt="${c_mag}${c_bld}"
        role_fmt="$c_cyn"
      else
        marker="  "
        name_fmt=""
        role_fmt="$c_dim"
      fi

      printf -v line '%s%-16s%s %s%-10s%s %s%-11s%s %-8s %-6s %s%s%s\033[K\n' \
        "$name_fmt" "${marker}${names[$i]}" "$c_rst" \
        "$c_dim" "${modes[$i]}" "$c_rst" \
        "$st_col" "$state_txt" "$c_rst" \
        "$mem" "$tasks" \
        "$role_fmt" "${roles[$i]}" "$c_rst"
      frame+="$line"
    done

    frame+=$'\033[K\n'
    printf -v line '  %s[up/dn,j/k]%s select  %s[s]%s start/stop  %s[r]%s restart  %s[l]%s logs  %s[f]%s follow\033[K\n' \
      "$c_bld" "$c_rst" "$c_bld" "$c_rst" "$c_bld" "$c_rst" "$c_bld" "$c_rst" "$c_bld" "$c_rst"
    frame+="$line"
    printf -v line '  %s[a]%s apply           %s[d]%s doctor      %s[R]%s refresh  %s[q]%s quit\033[K\n' \
      "$c_bld" "$c_rst" "$c_bld" "$c_rst" "$c_bld" "$c_rst" "$c_bld" "$c_rst"
    frame+="$line"
    frame+=$'\033[J'

    printf '%s' "$frame"

    key=""
    rc=0
    IFS= read -rsn1 -t 2 key || rc=$?
    if ((rc > 128)); then
      continue
    fi

    if [[ "$key" == $'\x1b' ]]; then
      seq=""
      IFS= read -rsn2 -t 0.05 seq || true
      case "$seq" in
        "[A") sel=$(((sel - 1 + n_svc) % n_svc)) ;;
        "[B") sel=$(((sel + 1) % n_svc)) ;;
      esac
      continue
    fi

    case "$key" in
      q|Q) break ;;
      k) sel=$(((sel - 1 + n_svc) % n_svc)) ;;
      j) sel=$(((sel + 1) % n_svc)) ;;
      R) continue ;;
      s|r|l|""|f|a|d)
        local target="${names[$sel]}"
        local unit="${units[$sel]}"
        _tui_leave
        printf '\033[H\033[2J'
        case "$key" in
          s)
            local cur_state
            cur_state="$(systemctl show -p ActiveState --value "$unit" 2>/dev/null || echo inactive)"
            if [[ "$cur_state" == "active" ]]; then
              (cmd_toggle "$target" "stop") || true
            else
              (cmd_toggle "$target" "start") || true
            fi
            _tui_pause
            ;;
          r)
            (cmd_toggle "$target" "restart") || true
            _tui_pause
            ;;
          l|"")
            log_step "Last 60 lines: ${target} (${unit})"
            cmd_logs "$target" 60 0 || true
            _tui_pause
            ;;
          f)
            printf '%sLive logs: %s (Ctrl+C returns to TUI)%s\n\n' "$c_cyn" "$target" "$c_rst"
            trap ':' INT
            journalctl -u "$unit" -n 30 -f --no-pager 2>&1 | highlight_stream || true
            trap '_tui_leave' EXIT INT TERM
            ;;
          a)
            (cmd_apply "$repo_root") || true
            _tui_pause
            ;;
          d)
            (cmd_doctor "$repo_root") || true
            _tui_pause
            ;;
        esac
        _tui_enter
        ;;
    esac
  done

  _tui_leave
  trap - EXIT INT TERM
}
