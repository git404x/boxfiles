#!/usr/bin/env bash
# Declarative operations: install, status, diff, apply, doctor, clean, toggle, logs.

_ZSWAP_MODLOAD="/etc/modules-load.d/99-boxd-zswap.conf"
_ZSWAP_UNIT="/etc/systemd/system/boxd-zswap.service"
_ZRAM_CONF="/etc/systemd/zram-generator.conf"

_is_nix_managed_shell() {
  [[ -e /etc/NIXOS ]] && return 0
  local target=""
  for target in "${HOME}/.bashrc" "${HOME}/.bash_profile" "${HOME}/.zshrc" "${HOME}/.config/fish/config.fish"; do
    if [[ -L "$target" ]]; then
      local resolved=""
      resolved="$(readlink -f -- "$target" 2>/dev/null || true)"
      [[ "$resolved" == /nix/store/* ]] && return 0
    fi
  done
  return 1
}

cmd_install() {
  local repo_root="$1"
  local bin_src="${repo_root}/bin/boxd"
  local bin_dir="${HOME}/.local/bin"
  local bin_dst="${bin_dir}/boxd"

  [[ -f "$bin_src" ]] || die "Missing entrypoint: ${bin_src}"
  chmod +x -- "$bin_src"
  mkdir -p -- "$bin_dir"
  ln -sfn -- "$bin_src" "$bin_dst"
  log_ok "Installed symlink: ${bin_dst} -> ${bin_src}"

  case ":${PATH}:" in
    *":${bin_dir}:"*)
      log_ok "${bin_dir} is already in PATH"
      return 0
      ;;
  esac

  if _is_nix_managed_shell; then
    log_warn "${bin_dir} is not currently in PATH; Nix/Home-Manager detected — leaving shell config untouched."
    log_info "To add it declaratively in Nix/Home Manager: home.sessionPath = [ \"\$HOME/.local/bin\" ];"
    return 0
  fi

  local sh_name=""
  sh_name="$(basename "${SHELL:-bash}")"
  if [[ "$sh_name" == "bash" && -d "${HOME}/.bashrc.d" && -w "${HOME}/.bashrc.d" ]]; then
    local dropin="${HOME}/.bashrc.d/10-boxd-path.sh"
    cat > "$dropin" <<'EOF'
# boxd-path: expose user-local ~/.local/bin utilities
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
EOF
    chmod 0644 -- "$dropin"
    log_ok "Added PATH hook: ${dropin} (reload shell or: source ~/.bashrc)"
    return 0
  fi

  if [[ "$sh_name" == "fish" ]]; then
    local fish_d="${HOME}/.config/fish/conf.d"
    if mkdir -p -- "$fish_d" 2>/dev/null && [[ -w "$fish_d" ]]; then
      cat > "${fish_d}/10-boxd-path.fish" <<'EOF'
# boxd-path: expose user-local ~/.local/bin utilities
fish_add_path -g "$HOME/.local/bin"
EOF
      log_ok "Added Fish PATH hook: ${fish_d}/10-boxd-path.fish"
      return 0
    fi
  fi

  local rc_target="${HOME}/.bashrc"
  [[ "$sh_name" == "zsh" ]] && rc_target="${HOME}/.zshrc"
  [[ ! -e "$rc_target" && -f "${HOME}/.profile" ]] && rc_target="${HOME}/.profile"

  if [[ ! -w "$rc_target" && ( -e "$rc_target" || ! -w "$HOME" ) ]]; then
    log_warn "${bin_dir} not in PATH and ${rc_target} is not writable."
    log_info "Add manually: export PATH=\"\$HOME/.local/bin:\$PATH\""
    return 0
  fi

  if grep -qF '# >>> boxd-path >>>' "$rc_target" 2>/dev/null; then
    log_ok "PATH hook already present in ${rc_target} (restart shell to apply)"
  else
    cat >> "$rc_target" <<'EOF'

# >>> boxd-path >>>
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
# <<< boxd-path <<<
EOF
    log_ok "Added PATH block to ${rc_target} (reload shell or: source ${rc_target})"
  fi
}

cmd_uninstall() {
  local repo_root="$1"
  local bin_dst="${HOME}/.local/bin/boxd"
  local bin_src="${repo_root}/bin/boxd"

  if [[ -L "$bin_dst" ]]; then
    local resolved=""
    resolved="$(readlink -f -- "$bin_dst" 2>/dev/null || true)"
    if [[ "$resolved" == "$bin_src" || "$resolved" == */bin/boxd ]]; then
      rm -f -- "$bin_dst"
      log_ok "Removed symlink: ${bin_dst}"
    else
      log_warn "Skipped ${bin_dst}: points elsewhere (${resolved})"
    fi
  elif [[ -e "$bin_dst" ]]; then
    log_warn "Skipped ${bin_dst}: not a symlink"
  else
    log_info "No symlink at ${bin_dst}"
  fi

  local f
  for f in "${HOME}/.bashrc.d/10-boxd-path.sh" "${HOME}/.config/fish/conf.d/10-boxd-path.fish"; do
    if [[ -f "$f" ]] && grep -qF 'boxd-path' "$f"; then
      rm -f -- "$f"
      log_ok "Removed PATH hook: ${f}"
    fi
  done

  for f in "${HOME}/.bashrc" "${HOME}/.zshrc" "${HOME}/.profile"; do
    if [[ -f "$f" && -w "$f" ]] && grep -qF '# >>> boxd-path >>>' "$f"; then
      local tmp
      tmp="$(mktemp)"
      awk '/^# >>> boxd-path >>>$/ {skip=1; next} /^# <<< boxd-path <<<$/ {skip=0; next} !skip {print}' "$f" > "$tmp"
      mv -f -- "$tmp" "$f"
      log_ok "Removed PATH block from ${f}"
    fi
  done
}

run_privileged() {
  if ((EUID == 0)); then
    "$@"
  else
    sudo "$@"
  fi
}

ensure_sudo() {
  if ((EUID != 0)); then
    log_info "Elevating via sudo strictly for system sync & service reload..."
    sudo -v || die "sudo authentication failed"
  fi
}

unit_name_for_svc() {
  local name="$1"
  local kind="$2"
  local quadlet="${3:-}"
  if [[ "$kind" == "pod" && -n "$quadlet" ]]; then
    local base
    base="$(basename "$quadlet" .pod)"
    printf '%s-pod\n' "$base"
  else
    printf '%s\n' "$name"
  fi
}

fmt_bytes() {
  local val="${1:-}"
  if [[ ! "$val" =~ ^[0-9]+$ ]] || ((val == 0)); then
    printf -- '-'
    return
  fi
  if ((val >= 1073741824)); then
    local t=$(((val * 10) / 1073741824))
    printf '%d.%dG' "$((t / 10))" "$((t % 10))"
  elif ((val >= 1048576)); then
    local t=$(((val * 10) / 1048576))
    printf '%d.%dM' "$((t / 10))" "$((t % 10))"
  else
    printf '%dK' "$((val / 1024))"
  fi
}

# Query all units in a single systemctl subprocess. Prints lines:
# <unit>\t<ActiveState>\t<SubState>\t<MemoryCurrent>\t<TasksCurrent>
query_units_batch() {
  local -a units=("$@")
  if ((${#units[@]} == 0)); then
    return 0
  fi

  local raw
  raw="$(systemctl show -p Id,ActiveState,SubState,MemoryCurrent,TasksCurrent -- "${units[@]}" 2>/dev/null || true)"

  awk -v count="${#units[@]}" -v unit_csv="$(IFS='|'; printf '%s' "${units[*]}")" '
    BEGIN {
      n_names = split(unit_csv, names, "|")
      RS = ""
      FS = "\n"
      idx = 0
    }
    {
      idx++
      if (idx > n_names) next
      act = "unknown"; sub_s = "-"; mem = ""; tasks = "-"
      for (i = 1; i <= NF; i++) {
        eq = index($i, "=")
        if (eq > 0) {
          k = substr($i, 1, eq - 1)
          v = substr($i, eq + 1)
          if (k == "ActiveState") act = v
          else if (k == "SubState") sub_s = v
          else if (k == "MemoryCurrent") mem = v
          else if (k == "TasksCurrent") tasks = v
        }
      }
      if (tasks == "" || tasks == "[not set]") tasks = "-"
      if (mem == "[not set]") mem = ""
      printf "%s|%s|%s|%s|%s\n", names[idx], act, sub_s, mem, tasks
    }
    END {
      for (j = idx + 1; j <= n_names; j++) {
        printf "%s|unknown|-||-\n", names[j]
      }
    }
  ' <<<"$raw"
}

check_repo_hygiene() {
  local repo_root="$1"
  local uid issues=0
  uid="$(id -u)"

  local entry f_uid f_mode f_path perm_last
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    f_uid="${entry%%:*}"
    local rest="${entry#*:}"
    f_mode="${rest%%:*}"
    f_path="${rest#*:}"
    if [[ "$f_uid" != "$uid" ]]; then
      log_warn "Non-user-owned file in repo (uid=${f_uid}): ${f_path}"
      issues=$((issues + 1))
    fi
    perm_last="${f_mode: -1}"
    if (( (8#${perm_last} & 2) != 0 )); then
      log_error "World-writable file in repo (mode ${f_mode}): ${f_path}"
      issues=$((issues + 1))
    fi
  done < <(
    find "$repo_root" \( -path '*/.git' -o -path '*/logs' \) -prune \
      -o \( ! -user "$uid" -o -perm -002 \) -printf '%U:%m:%p\n' 2>/dev/null
  )

  printf '%d\n' "$issues"
}

files_differ() {
  local live="$1"
  local staged="$2"
  if [[ -r "$live" ]]; then
    ! cmp -s -- "$live" "$staged"
    return $?
  fi
  if run_privileged test -f "$live" 2>/dev/null; then
    ! run_privileged cmp -s -- "$live" "$staged"
    return $?
  fi
  return 0
}

_show_file_diff() {
  local live="$1"
  local staged="$2"
  local label="$3"

  if [[ ! -e "$live" ]]; then
    log_warn "Missing live file (will create): ${live}"
    return 0
  fi

  local diff_out="" rc=0
  if [[ -r "$live" ]]; then
    diff_out="$(diff -u --label "$live" --label "staged/${label}" "$live" "$staged")" || rc=$?
  else
    diff_out="$(run_privileged diff -u --label "$live" --label "staged/${label}" "$live" "$staged")" || rc=$?
  fi

  if ((rc == 0)); then
    log_ok "Unchanged: ${label}"
  elif ((rc == 1)); then
    log_warn "Changed: ${label}"
    printf '%s\n' "$diff_out"
  else
    die "diff failed (${rc}) comparing ${live} against staged/${label}"
  fi
}

_service_exists_or_die() {
  local target="$1"
  local found
  found="$(manifest_q ".services[] | select(.name == \"${target}\") | .name")"
  if [[ -z "$found" ]]; then
    local all
    all="$(manifest_q '[.services[].name] | join(", ")')"
    die "Unknown service '${target}'. Declared: ${all}"
  fi
}

cmd_status() {
  local host_name pub_ip ts_ip
  host_name="$(manifest_q '.host.name')"
  pub_ip="$(manifest_q '.host.public_ip')"
  ts_ip="$(manifest_q '.host.tailscale_ip')"

  log_step "Host ${host_name} (${pub_ip} | ts ${ts_ip})"
  printf '%-16s %-10s %-11s %-8s %-6s %s\n' "SERVICE" "MODE" "STATE" "MEM" "TASKS" "ROLE"
  printf '%.0s-' {1..78}; printf '\n'

  local -a names=() modes=() roles=() units=()
  local name kind mode quad role
  while IFS=$'\x1f' read -r name kind mode quad role; do
    names+=("$name")
    modes+=("$mode")
    roles+=("$role")
    units+=("$(unit_name_for_svc "$name" "$kind" "$quad")")
  done < <(manifest_q '.services[] | [.name, .kind, .mode, (.quadlet // ""), .role] | join("\u001f")')

  local -A st_act=() st_mem=() st_tasks=()
  local u act mem tasks
  while IFS='|' read -r u act _ mem tasks; do
    st_act["$u"]="$act"
    st_mem["$u"]="$(fmt_bytes "$mem")"
    st_tasks["$u"]="$tasks"
  done < <(query_units_batch "${units[@]}")

  local i state_txt
  for ((i = 0; i < ${#names[@]}; i++)); do
    u="${units[$i]}"
    act="${st_act[$u]:-unknown}"
    if [[ "${modes[$i]}" == "ondemand" && "$act" != "active" ]]; then
      state_txt="off(demand)"
    else
      state_txt="$act"
    fi
    printf '%-16s %-10s %-11s %-8s %-6s %s\n' \
      "${names[$i]}" "${modes[$i]}" "$state_txt" "${st_mem[$u]:--}" "${st_tasks[$u]:--}" "${roles[$i]}"
  done
}

cmd_diff() {
  local repo_root="$1"
  local host_name qdir caddy_dst sysctl_dst journald_dst
  host_name="$(manifest_q '.host.name')"
  qdir="$(manifest_q '.paths.quadlet_dir')"
  caddy_dst="$(manifest_q '.paths.caddyfile // empty')"
  sysctl_dst="$(manifest_q '.paths.sysctl_conf')"
  journald_dst="$(manifest_q '.paths.journald_conf')"

  log_step "Declarative diff for ${host_name} (read-only)"
  local stage
  stage="$(mktemp -d)"
  # Clean staging directory on function return or exit
  trap 'rm -rf -- "'"$stage"'"' RETURN

  stage_all "$repo_root" "$stage"

  local qrel base
  while IFS= read -r qrel; do
    [[ -n "$qrel" ]] || continue
    base="$(basename "$qrel")"
    _show_file_diff "${qdir}/${base}" "${stage}/quadlets/${base}" "quadlets/${base}"
  done < <(manifest_q '.services[] | select(.kind == "pod" or .kind == "container") | .quadlet')

  if [[ -n "$caddy_dst" && -f "${stage}/caddy/Caddyfile" ]]; then
    _show_file_diff "$caddy_dst" "${stage}/caddy/Caddyfile" "Caddyfile"
  fi
  _show_file_diff "$sysctl_dst" "${stage}/sys/hardening.sysctl" "hardening.sysctl"
  _show_file_diff "$journald_dst" "${stage}/sys/journald.conf" "journald.conf"

  local swap_mode disable_zram nvim_dst editor_dst
  swap_mode="$(manifest_q '.swap.mode // "none"')"
  disable_zram="$(manifest_q '.swap.disable_zram // false')"
  nvim_dst="$(manifest_q '.paths.nvim_dir // empty')"
  editor_dst="$(manifest_q '.paths.editor_profile // empty')"
  if [[ "$swap_mode" == "zswap" ]]; then
    _show_file_diff "$_ZSWAP_MODLOAD" "${stage}/sys/zswap.modules" "zswap.modules"
    _show_file_diff "$_ZSWAP_UNIT" "${stage}/sys/zswap.service" "zswap.service"
  fi
  if [[ -n "$nvim_dst" && -d "${stage}/nvim" ]]; then
    local nfile nrel
    while IFS= read -r nfile; do
      [[ -n "$nfile" ]] || continue
      nrel="${nfile#"${stage}"/nvim/}"
      _show_file_diff "${nvim_dst}/${nrel}" "$nfile" "nvim/${nrel}"
    done < <(find "${stage}/nvim" -type f | sort)
  fi
  if [[ -n "$editor_dst" && -f "${stage}/sys/editor.profile" ]]; then
    _show_file_diff "$editor_dst" "${stage}/sys/editor.profile" "editor.profile"
  fi
  if [[ "$disable_zram" == "true" ]] && run_privileged test -e "$_ZRAM_CONF" 2>/dev/null; then
    log_warn "Legacy zram config present (apply will remove): ${_ZRAM_CONF}"
  fi

  local sup
  while IFS= read -r sup; do
    [[ -n "$sup" ]] || continue
    if run_privileged test -e "$sup" 2>/dev/null; then
      log_warn "Superseded config present (apply will remove): ${sup}"
    fi
  done < <(manifest_q '.paths.supersedes // [] | .[]')
}

cmd_apply() {
  local repo_root="$1"
  local host_name qdir caddy_dst sysctl_dst journald_dst
  host_name="$(manifest_q '.host.name')"
  qdir="$(manifest_q '.paths.quadlet_dir')"
  caddy_dst="$(manifest_q '.paths.caddyfile // empty')"
  sysctl_dst="$(manifest_q '.paths.sysctl_conf')"
  journald_dst="$(manifest_q '.paths.journald_conf')"

  log_step "Applying declarative manifest for ${host_name}"

  local hygiene
  hygiene="$(check_repo_hygiene "$repo_root")"
  if ((hygiene > 0)); then
    die "Repo ownership/permission check failed (${hygiene} issue(s))"
  fi

  local stage
  stage="$(mktemp -d)"
  trap 'rm -rf -- "'"$stage"'"' RETURN

  log_progress 1 7 "Rendering & validating templates (unprivileged)"
  stage_all "$repo_root" "$stage"
  local q_count
  q_count="$(find "${stage}/quadlets" -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')"
  log_ok "Rendered ${q_count} quadlet(s) + system configs with zero missing vars"

  log_progress 2 7 "Validating Caddyfile syntax (unprivileged)"
  local caddy_staged="${stage}/caddy/Caddyfile"
  if [[ -f "$caddy_staged" ]]; then
    caddy validate --config "$caddy_staged" >/dev/null || die "Caddyfile validation failed"
    log_ok "Caddyfile valid"
  else
    log_info "No Caddy service declared; skipped Caddyfile validation"
  fi

  ensure_sudo

  log_progress 3 7 "Verifying secret file permissions (0600) & container images"
  local svc_name kind mode qrel img sf stat_out
  while IFS=$'\x1f' read -r svc_name kind mode qrel img sf; do
    if [[ -n "$sf" ]]; then
      stat_out="$(run_privileged stat -c '%a:%u' "$sf" 2>/dev/null || true)"
      [[ -n "$stat_out" ]] || die "Missing secret_file for ${svc_name}: ${sf}"
      if [[ "$stat_out" != "600:0" ]]; then
        log_warn "Fixing permissions on ${sf} -> root:root 0600"
        run_privileged chown root:root "$sf"
        run_privileged chmod 600 "$sf"
      fi
    fi
    if [[ "$kind" == "container" && "$mode" == "core" && -n "$img" ]]; then
      if ! run_privileged podman image exists "$img" 2>/dev/null; then
        log_info "Pulling ${img}..."
        run_privileged podman pull "$img"
      fi
    fi
  done < <(manifest_q '.services[] | [.name, .kind, .mode, (.quadlet // ""), (.image // ""), (.secret_file // "")] | join("\u001f")')
  log_ok "Secrets (0600) & core images verified"

  log_progress 4 7 "Syncing declarative files -> /etc/"
  run_privileged mkdir -p -- "$qdir" "$(dirname "$sysctl_dst")" "$(dirname "$journald_dst")"
  if [[ -n "$caddy_dst" ]]; then
    run_privileged mkdir -p -- "$(dirname "$caddy_dst")"
  fi

  local -A declared_quads=()
  local -a restart_units=()
  local base headscale_touched=0
  while IFS=$'\x1f' read -r svc_name kind mode qrel; do
    base="$(basename "$qrel")"
    declared_quads["$base"]=1
    if files_differ "${qdir}/${base}" "${stage}/quadlets/${base}"; then
      if [[ "$mode" == "core" ]]; then
        restart_units+=("$(unit_name_for_svc "$svc_name" "$kind" "$qrel")")
        if [[ "$svc_name" == headscale* ]]; then
          headscale_touched=1
        fi
      fi
      run_privileged install -m 0644 -o root -g root "${stage}/quadlets/${base}" "${qdir}/${base}"
    fi
  done < <(manifest_q '.services[] | select(.kind == "pod" or .kind == "container") | [.name, .kind, .mode, .quadlet] | join("\u001f")')

  # Remove only unmanaged quadlet files inside quadlet_dir
  local -a stale_quads=()
  local live_q live_base
  while IFS= read -r live_q; do
    [[ -n "$live_q" ]] || continue
    live_base="$(basename "$live_q")"
    if [[ -z "${declared_quads[$live_base]:-}" ]]; then
      stale_quads+=("$live_q")
    fi
  done < <(run_privileged find "$qdir" -maxdepth 1 -type f 2>/dev/null || true)

  if ((${#stale_quads[@]} > 0)); then
    log_warn "Removing stale quadlet(s): ${stale_quads[*]}"
    run_privileged rm -f -- "${stale_quads[@]}"
  fi

  local caddy_changed=0 sysctl_changed=0 journald_changed=0 zswap_changed=0
  if [[ -f "$caddy_staged" && -n "$caddy_dst" ]] && files_differ "$caddy_dst" "$caddy_staged"; then
    run_privileged install -m 0644 -o root -g root "$caddy_staged" "$caddy_dst"
    caddy_changed=1
  fi
  if files_differ "$sysctl_dst" "${stage}/sys/hardening.sysctl"; then
    run_privileged install -m 0644 -o root -g root "${stage}/sys/hardening.sysctl" "$sysctl_dst"
    sysctl_changed=1
  fi
  if files_differ "$journald_dst" "${stage}/sys/journald.conf"; then
    run_privileged install -m 0644 -o root -g root "${stage}/sys/journald.conf" "$journald_dst"
    journald_changed=1
  fi

  local swap_mode disable_zram nvim_dst editor_dst
  swap_mode="$(manifest_q '.swap.mode // "none"')"
  disable_zram="$(manifest_q '.swap.disable_zram // false')"
  nvim_dst="$(manifest_q '.paths.nvim_dir // empty')"
  editor_dst="$(manifest_q '.paths.editor_profile // empty')"
  if [[ "$swap_mode" == "zswap" ]]; then
    run_privileged mkdir -p -- /etc/modules-load.d
    if files_differ "$_ZSWAP_MODLOAD" "${stage}/sys/zswap.modules"; then
      run_privileged install -m 0644 -o root -g root "${stage}/sys/zswap.modules" "$_ZSWAP_MODLOAD"
      zswap_changed=1
    fi
    if files_differ "$_ZSWAP_UNIT" "${stage}/sys/zswap.service"; then
      run_privileged install -m 0644 -o root -g root "${stage}/sys/zswap.service" "$_ZSWAP_UNIT"
      zswap_changed=1
    fi
  fi

  if [[ -n "$nvim_dst" && -d "${stage}/nvim" ]]; then
    [[ "$nvim_dst" != "/" ]] || die "Refusing invalid nvim_dir: ${nvim_dst}"
    run_privileged mkdir -p -- "$nvim_dst"
    local -A declared_nvim=()
    local nfile nrel
    while IFS= read -r nfile; do
      [[ -n "$nfile" ]] || continue
      nrel="${nfile#"${stage}"/nvim/}"
      declared_nvim["$nrel"]=1
      if files_differ "${nvim_dst}/${nrel}" "$nfile"; then
        run_privileged install -D -m 0644 -o root -g root "$nfile" "${nvim_dst}/${nrel}"
      fi
    done < <(find "${stage}/nvim" -type f | sort)

    while IFS= read -r nfile; do
      [[ -n "$nfile" ]] || continue
      nrel="${nfile#"${nvim_dst}"/}"
      if [[ -z "${declared_nvim[$nrel]:-}" ]]; then
        log_warn "Removing stale nvim file: ${nfile}"
        run_privileged rm -f -- "$nfile"
      fi
    done < <(run_privileged find "$nvim_dst" -type f 2>/dev/null || true)
    run_privileged find "$nvim_dst" -mindepth 1 -type d -empty -delete 2>/dev/null || true
    run_privileged find "$nvim_dst" -type d -exec chmod 0755 {} +
  fi

  if [[ -n "$editor_dst" && -f "${stage}/sys/editor.profile" ]]; then
    if files_differ "$editor_dst" "${stage}/sys/editor.profile"; then
      run_privileged install -D -m 0644 -o root -g root "${stage}/sys/editor.profile" "$editor_dst"
    fi
  fi

  local sup unit_removed=0
  while IFS= read -r sup; do
    [[ -n "$sup" ]] || continue
    if run_privileged test -e "$sup" 2>/dev/null || run_privileged test -L "$sup" 2>/dev/null; then
      if [[ "$sup" == /etc/systemd/system/*.service ]]; then
        local u_name="${sup##*/}"
        run_privileged systemctl disable --now "$u_name" 2>/dev/null || true
        run_privileged systemctl reset-failed "$u_name" 2>/dev/null || true
        unit_removed=1
      fi
      [[ "$sup" == /etc/sysctl.d/* ]] && sysctl_changed=1
      [[ "$sup" == /etc/systemd/journald.conf.d/* ]] && journald_changed=1
      run_privileged rm -f -- "$sup"
      log_ok "Removed superseded config: ${sup}"
    fi
  done < <(manifest_q '.paths.supersedes // [] | .[]')
  log_ok "Files synced to /etc/"

  log_progress 5 7 "Applying sysctl, swap/zswap, journald, & disabled units"
  if ((sysctl_changed == 1)); then
    run_privileged sysctl --system >/dev/null
    log_ok "Sysctl hardening & VM tuning applied"
  fi
  if ((journald_changed == 1)); then
    run_privileged systemctl restart systemd-journald
    log_ok "Journald limits applied"
  fi
  if [[ "$swap_mode" == "zswap" ]]; then
    local z_comp
    z_comp="$(manifest_q '.swap.compressor // "zstd"')"
    run_privileged modprobe -q "$z_comp" 2>/dev/null || true
    run_privileged systemctl daemon-reload
    run_privileged systemctl enable boxd-zswap.service >/dev/null
    if ((zswap_changed == 1)) || ! systemctl is-active --quiet boxd-zswap.service; then
      run_privileged systemctl restart boxd-zswap.service
    fi
    log_ok "zswap active (${z_comp}, shrinker=$(cat /sys/module/zswap/parameters/shrinker_enabled 2>/dev/null || echo '?'))"
  elif ((unit_removed == 1)); then
    run_privileged systemctl daemon-reload
  fi

  if [[ "$disable_zram" == "true" ]]; then
    if run_privileged test -e "$_ZRAM_CONF" 2>/dev/null; then
      run_privileged rm -f -- "$_ZRAM_CONF"
      run_privileged systemctl daemon-reload
      log_ok "Removed legacy ${_ZRAM_CONF}"
    fi
    local -a active_zram=()
    local zdev
    while IFS= read -r zdev; do
      [[ -n "$zdev" ]] && active_zram+=("$zdev")
    done < <(awk '$1 ~ /^\/dev\/zram/ {print $1}' /proc/swaps 2>/dev/null || true)
    if ((${#active_zram[@]} > 0)); then
      if awk '$1 ~ /^\// && $1 !~ /^\/dev\/zram/ {found=1} END{exit !found}' /proc/swaps 2>/dev/null; then
        for zdev in "${active_zram[@]}"; do
          log_info "Draining ${zdev} safely onto backing swap..."
          run_privileged swapoff "$zdev"
          run_privileged zramctl --reset "$zdev" 2>/dev/null || true
          log_ok "Disabled ${zdev}"
        done
      else
        log_warn "Skipped swapoff ${active_zram[*]}: no non-zram backing swap active (avoiding OOM)"
      fi
    fi
  fi

  local du
  while IFS= read -r du; do
    [[ -n "$du" ]] || continue
    if systemctl is-enabled --quiet "$du" 2>/dev/null || systemctl is-active --quiet "$du" 2>/dev/null; then
      run_privileged systemctl disable --now "$du" 2>/dev/null || true
    fi
    run_privileged systemctl reset-failed "$du" 2>/dev/null || true
  done < <(manifest_q '.disable_units // [] | .[]')

  log_progress 6 7 "Reconciling declarative firewalld zone"
  local fw_zone
  fw_zone="$(manifest_q '.firewall.zone')"
  local -A fw_allowed=() fw_current=()
  local -a allowed_list=()
  local p
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    fw_allowed["$p"]=1
    allowed_list+=("$p")
  done < <(manifest_q '.firewall.ports // [] | .[]' | sort -u)

  local cur_ports
  cur_ports="$(run_privileged firewall-cmd --zone="$fw_zone" --list-ports --permanent)"
  for p in $cur_ports; do
    fw_current["$p"]=1
  done

  local fw_changed=0
  for p in "${!fw_current[@]}"; do
    if [[ -z "${fw_allowed[$p]:-}" ]]; then
      log_warn "Removing undeclared port: ${p}"
      run_privileged firewall-cmd --zone="$fw_zone" --remove-port="$p" --permanent >/dev/null
      fw_changed=1
    fi
  done
  for p in "${allowed_list[@]}"; do
    if [[ -z "${fw_current[$p]:-}" ]]; then
      log_info "Adding declared port: ${p}"
      run_privileged firewall-cmd --zone="$fw_zone" --add-port="$p" --permanent >/dev/null
      fw_changed=1
    fi
  done
  if ((fw_changed == 1)); then
    run_privileged firewall-cmd --reload >/dev/null
  fi
  log_ok "Firewall zone '${fw_zone}' locked to: ${allowed_list[*]}"

  log_progress 7 7 "Reloading systemd & reconciling services"
  run_privileged systemctl daemon-reload
  if ((caddy_changed == 1)); then
    run_privileged systemctl reload-or-restart caddy
    log_ok "Caddy reloaded"
  fi
  if ((${#restart_units[@]} > 0)); then
    log_info "Restarting changed unit(s): ${restart_units[*]}"
    run_privileged systemctl restart "${restart_units[@]}"
    if ((headscale_touched == 1)); then
      log_warn "Headscale restarted: if clients log 'forcing port 443 dial', run 'sudo systemctl restart tailscaled' on them if control sync pauses."
    fi
  fi

  local -a core_units=()
  while IFS=$'\x1f' read -r svc_name kind mode qrel; do
    if [[ "$mode" == "core" ]]; then
      core_units+=("$(unit_name_for_svc "$svc_name" "$kind" "$qrel")")
    fi
  done < <(manifest_q '.services[] | [.name, .kind, .mode, (.quadlet // "")] | join("\u001f")')
  if ((${#core_units[@]} > 0)); then
    run_privileged systemctl start "${core_units[@]}"
  fi
  log_ok "Core services running; on-demand frontends stay OFF by default"
}

cmd_doctor() {
  local repo_root="$1"
  local host_name issues=0
  host_name="$(manifest_q '.host.name')"
  log_step "Security, Resource & Integrity Doctor (${host_name})"

  local hygiene
  hygiene="$(check_repo_hygiene "$repo_root")"
  issues=$((issues + hygiene))

  local failed
  failed="$(systemctl --failed --plain --no-legend 2>/dev/null || true)"
  if [[ -z "$failed" ]]; then
    log_ok "Zero failed systemd units"
  else
    log_error "Failed systemd unit(s):
${failed}"
    issues=$((issues + 1))
  fi

  ensure_sudo
  local qdir
  qdir="$(manifest_q '.paths.quadlet_dir')"

  local -a names=() kinds=() modes=() quads=() secrets=() units=() loop_ports=()
  local name kind mode quad sf lport
  while IFS=$'\x1f' read -r name kind mode quad sf lport; do
    names+=("$name")
    kinds+=("$kind")
    modes+=("$mode")
    quads+=("$quad")
    secrets+=("$sf")
    units+=("$(unit_name_for_svc "$name" "$kind" "$quad")")
    [[ -n "$lport" ]] && loop_ports+=("$lport")
  done < <(manifest_q '.services[] | [.name, .kind, .mode, (.quadlet // ""), (.secret_file // ""), (.loopback_port // "" | tostring)] | join("\u001f")')

  local -A st_act=()
  local u act mem tasks
  while IFS='|' read -r u act _ mem tasks; do
    st_act["$u"]="$act"
  done < <(query_units_batch "${units[@]}")

  local i stat_out inspect_out ro caps cmem
  for ((i = 0; i < ${#names[@]}; i++)); do
    name="${names[$i]}"
    kind="${kinds[$i]}"
    mode="${modes[$i]}"
    sf="${secrets[$i]}"
    u="${units[$i]}"
    act="${st_act[$u]:-unknown}"

    if [[ "$mode" == "core" && "$act" != "active" ]]; then
      log_error "Core unit inactive: ${name} (${act})"
      issues=$((issues + 1))
    elif [[ "$mode" == "ondemand" ]]; then
      if [[ "$act" == "active" ]]; then
        log_warn "On-demand service running: ${name} (stop when idle)"
      else
        log_ok "On-demand service OFF: ${name}"
      fi
    fi

    if [[ -n "$sf" ]]; then
      stat_out="$(run_privileged stat -c '%a:%u' "$sf" 2>/dev/null || printf 'missing')"
      if [[ "$stat_out" == "600:0" ]]; then
        log_ok "Secret 0600 root:root -> ${sf}"
      else
        log_error "Bad secret file state (${stat_out}) -> ${sf}"
        issues=$((issues + 1))
      fi
    fi

    if [[ "$kind" == "pod" || "$kind" == "container" ]]; then
      local qbase qfile vol_path
      qbase="$(basename "${quads[$i]}")"
      qfile="${qdir}/${qbase}"
      if run_privileged test -f "$qfile" 2>/dev/null; then
        # $2 is awk's field variable
        # shellcheck disable=SC2016
        while IFS= read -r vol_path; do
          [[ -n "$vol_path" ]] || continue
          if ! run_privileged test -e "$vol_path" 2>/dev/null; then
            log_error "Missing volume host path (${name}): ${vol_path}"
            issues=$((issues + 1))
          fi
        done < <(run_privileged awk -F'[:=]' '/^Volume=\//{print $2}' "$qfile" 2>/dev/null || true)
      fi
    fi

    if [[ "$kind" == "container" && "$act" == "active" ]]; then
      inspect_out="$(run_privileged podman inspect "$name" --format '{{.HostConfig.ReadonlyRootfs}}|{{len .HostConfig.CapDrop}}|{{.HostConfig.Memory}}' 2>/dev/null || true)"
      if [[ -n "$inspect_out" ]]; then
        IFS='|' read -r ro caps cmem <<<"$inspect_out"
        if [[ "$ro" == "true" && "$caps" =~ ^[0-9]+$ && "$cmem" =~ ^[0-9]+$ ]] && ((caps > 0 && cmem > 0)); then
          log_ok "Hardened ${name} (RO=${ro}, CapDrop=${caps}, Mem=$((cmem / 1048576))M)"
        else
          log_warn "Partial hardening on ${name}: RO=${ro} CapDrop=${caps} Mem=${cmem}"
        fi
      fi
    fi
  done

  if ((${#loop_ports[@]} > 0)); then
    local ports_csv leaked
    ports_csv="$(IFS=','; printf '%s' "${loop_ports[*]}")"
    leaked="$(run_privileged ss -tlnH | awk -v csv="$ports_csv" '
      BEGIN {
        n = split(csv, arr, ",")
        for (i = 1; i <= n; i++) watch[arr[i]] = 1
      }
      {
        if (match($4, /:[0-9]+$/)) {
          addr = substr($4, 1, RSTART - 1)
          port = substr($4, RSTART + 1)
          if ((addr == "0.0.0.0" || addr == "*" || addr == "[::]" || addr == "::") && (port in watch)) {
            print $0
          }
        }
      }
    ')"
    if [[ -z "$leaked" ]]; then
      log_ok "Loopback isolation intact for ports: ${loop_ports[*]}"
    else
      log_error "Publicly exposed internal port(s):
${leaked}"
      issues=$((issues + 1))
    fi
  fi

  local sup
  while IFS= read -r sup; do
    [[ -n "$sup" ]] || continue
    if run_privileged test -e "$sup" 2>/dev/null || run_privileged test -L "$sup" 2>/dev/null; then
      log_warn "Superseded config still present (run apply): ${sup}"
      issues=$((issues + 1))
    fi
  done < <(manifest_q '.paths.supersedes // [] | .[]')

  local vm_sw vm_pc vm_vp vm_ws vm_wb
  vm_sw="$(manifest_q '.vars.VM_SWAPPINESS // empty')"
  vm_pc="$(manifest_q '.vars.VM_PAGE_CLUSTER // empty')"
  vm_vp="$(manifest_q '.vars.VM_VFS_CACHE_PRESSURE // empty')"
  vm_ws="$(manifest_q '.vars.VM_WATERMARK_SCALE_FACTOR // empty')"
  vm_wb="$(manifest_q '.vars.VM_WATERMARK_BOOST_FACTOR // empty')"
  if [[ -n "$vm_sw" ]]; then
    local live_vm
    live_vm="$(sysctl -n vm.swappiness vm.page-cluster vm.vfs_cache_pressure vm.watermark_scale_factor vm.watermark_boost_factor 2>/dev/null | paste -sd' ' || true)"
    local exp_vm="${vm_sw} ${vm_pc} ${vm_vp} ${vm_ws} ${vm_wb}"
    if [[ "$live_vm" == "$exp_vm" ]]; then
      log_ok "VM sysctls synced (${live_vm})"
    else
      log_warn "VM sysctls drift: live='${live_vm}' expected='${exp_vm}'"
      issues=$((issues + 1))
    fi
  fi

  local swap_mode disable_zram
  swap_mode="$(manifest_q '.swap.mode // "none"')"
  disable_zram="$(manifest_q '.swap.disable_zram // false')"
  if [[ "$swap_mode" == "zswap" ]]; then
    local z_en z_sh z_co z_zp z_mp exp_co exp_zp exp_mp exp_sh
    z_en="$(cat /sys/module/zswap/parameters/enabled 2>/dev/null || echo '?')"
    z_sh="$(cat /sys/module/zswap/parameters/shrinker_enabled 2>/dev/null || echo '?')"
    z_co="$(cat /sys/module/zswap/parameters/compressor 2>/dev/null || echo '?')"
    z_zp="$(cat /sys/module/zswap/parameters/zpool 2>/dev/null || echo '?')"
    z_mp="$(cat /sys/module/zswap/parameters/max_pool_percent 2>/dev/null || echo '?')"
    exp_co="$(manifest_q '.swap.compressor // "zstd"')"
    exp_zp="$(manifest_q '.swap.zpool // "zsmalloc"')"
    exp_mp="$(manifest_q '.swap.max_pool_percent // 30')"
    exp_sh="$(manifest_q '.swap.shrinker_enabled // "Y"')"
    if [[ "$z_en" == "Y" && "$z_sh" == "$exp_sh" && "$z_co" == "$exp_co" && "$z_zp" == "$exp_zp" && "$z_mp" == "$exp_mp" ]] && systemctl is-enabled --quiet boxd-zswap.service; then
      log_ok "zswap healthy (${z_co}/${z_zp}, pool=${z_mp}%, shrinker=${z_sh})"
    else
      log_error "zswap mismatch: enabled=${z_en} shrinker=${z_sh} comp=${z_co} zpool=${z_zp} pool=${z_mp}%"
      issues=$((issues + 1))
    fi
  fi
  if [[ "$disable_zram" == "true" ]]; then
    if awk '$1 ~ /^\/dev\/zram/ {found=1} END{exit !found}' /proc/swaps 2>/dev/null || run_privileged test -e "$_ZRAM_CONF" 2>/dev/null; then
      log_warn "Legacy zram still active or configured"
      issues=$((issues + 1))
    else
      log_ok "zram disabled cleanly (no dual-pool contention)"
    fi
  fi

  local nvim_dst editor_dst
  nvim_dst="$(manifest_q '.paths.nvim_dir // empty')"
  editor_dst="$(manifest_q '.paths.editor_profile // empty')"
  if [[ -n "$nvim_dst" ]]; then
    if run_privileged test -r "${nvim_dst}/sysinit.vim" && command -v nvim >/dev/null 2>&1; then
      if (cd / && timeout 5 nvim --headless -c 'lua assert(vim.g.loaded_box_nvim == 1)' -c 'qa!' >/dev/null 2>&1); then
        log_ok "Neovim config healthy (${nvim_dst}, headless OK)"
      else
        log_error "Neovim startup failed under ${nvim_dst}"
        issues=$((issues + 1))
      fi
    else
      log_error "Missing Neovim sysinit.vim or nvim binary (${nvim_dst})"
      issues=$((issues + 1))
    fi
  fi
  if [[ -n "$editor_dst" ]]; then
    if run_privileged test -r "$editor_dst"; then
      log_ok "Editor profile active -> ${editor_dst}"
    else
      log_error "Missing editor profile: ${editor_dst}"
      issues=$((issues + 1))
    fi
  fi

  local mem_line disk_line
  mem_line="$(free -h | awk 'NR==2')"
  disk_line="$(df -h / | awk 'NR==2')"
  log_info "RAM:  ${mem_line}"
  log_info "Disk: ${disk_line}"

  if ((issues == 0)); then
    log_ok "Doctor passed with 0 issues"
    return 0
  fi
  log_warn "Doctor finished with ${issues} issue(s)"
  return 1
}

_expand_cleanup_target() {
  local raw="$1"
  [[ "$raw" == \~/* ]] && raw="${HOME}/${raw#\~/}"
  [[ "$raw" == "~" ]] && raw="$HOME"

  if [[ "$raw" == *[\*\?\[]* ]]; then
    local m
    while IFS= read -r m; do
      [[ -n "$m" ]] && printf '%s\n' "$m"
    done < <(compgen -G "$raw" 2>/dev/null | sort || true)
  elif [[ -e "$raw" || -L "$raw" ]]; then
    printf '%s\n' "$raw"
  fi
}

_safe_remove_path() {
  local p="$1"
  # Guard against catastrophic empty, root, or $HOME deletion
  if [[ -z "$p" || "$p" == "/" || "$p" == "$HOME" || "$p" == "${HOME}/" ]]; then
    die "Refusing unsafe cleanup path: '${p}'"
  fi
  if [[ -d "$p" && ! -L "$p" ]]; then
    chmod -R u+rwX -- "$p" 2>/dev/null || true
  fi
  if rm -rf -- "$p" 2>/dev/null; then
    log_ok "Removed: ${p}"
  else
    run_privileged rm -rf -- "$p"
    log_ok "Removed (via sudo): ${p}"
  fi
}

cmd_clean() {
  local repo_root="$1"
  local dry_run="$2"
  local auto_yes="$3"
  local no_upgrade="$4"

  local host_name
  host_name="$(manifest_q '.host.name')"
  log_step "Declarative Cleanup & OS Patch (${host_name})"

  local req
  while IFS= read -r req; do
    [[ -n "$req" ]] || continue
    run_privileged test -e "$req" || die "Safety gate failed: required path missing -> ${req}"
  done < <(manifest_q '.cleanup.required_state // [] | .[]')
  log_ok "Safety gate: all migrated /srv/ state paths verified present"

  ensure_sudo
  local du
  while IFS= read -r du; do
    [[ -n "$du" ]] || continue
    run_privileged systemctl reset-failed "$du" 2>/dev/null || true
  done < <(manifest_q '.disable_units // [] | .[]')

  cmd_doctor "$repo_root" || die "Doctor reported critical issues — fix before running cleanup!"

  local -a targets=()
  local raw expanded
  while IFS= read -r raw; do
    [[ -n "$raw" ]] || continue
    while IFS= read -r expanded; do
      [[ -n "$expanded" ]] && targets+=("$expanded")
    done < <(_expand_cleanup_target "$raw")
  done < <(manifest_q '.cleanup.paths // [] | .[]')

  if ((dry_run == 1)); then
    local t
    for t in "${targets[@]}"; do
      log_info "[dry-run] Would delete: ${t}"
    done
    log_info "[dry-run] Would prune rootless/root dead podman images/volumes & run dnf upgrade"
    return 0
  fi

  if ((auto_yes == 0)); then
    printf '\nFound %d declared cleanup path(s) + Podman/DNF cache cleanup.\n' "${#targets[@]}"
    local ans=""
    IFS= read -rp "Proceed? [y/N]: " ans
    case "${ans,,}" in
      y|yes) ;;
      *) log_warn "Aborted by user."; return 0 ;;
    esac
  fi

  log_progress 1 4 "Removing declared clutter & read-only Go/pip caches"
  local t
  for t in "${targets[@]}"; do
    _safe_remove_path "$t"
  done

  log_progress 2 4 "Pruning unused Podman containers, images & volumes"
  run_privileged podman image prune -f >/dev/null 2>&1 || true
  run_privileged podman volume prune -f >/dev/null 2>&1 || true
  if [[ -z "$(podman ps -q 2>/dev/null || true)" ]]; then
    podman system reset --force >/dev/null 2>&1 || true
  fi
  log_ok "Podman storage pruned"

  if ((no_upgrade == 0)); then
    log_progress 3 4 "Updating OS packages via DNF"
    run_privileged dnf upgrade -y
    run_privileged dnf clean all >/dev/null
    log_ok "OS packages updated & DNF cache cleared"
  else
    log_progress 3 4 "Skipping DNF upgrade (--no-upgrade)"
  fi

  log_progress 4 4 "Final post-clean doctor check"
  cmd_doctor "$repo_root"
}

cmd_toggle() {
  local target="$1"
  local action="$2"
  _service_exists_or_die "$target"
  case "$action" in
    start|stop|restart) ;;
    *) die "Invalid action '${action}'. Use start|stop|restart." ;;
  esac

  local row kind quad unit
  row="$(manifest_q ".services[] | select(.name == \"${target}\") | [.kind, (.quadlet // \"\")] | join(\"\\u001f\")")"
  IFS=$'\x1f' read -r kind quad <<<"$row"
  unit="$(unit_name_for_svc "$target" "$kind" "$quad")"

  ensure_sudo
  log_step "${action^}ing ${target} (${unit})"
  run_privileged systemctl "$action" "$unit"
  if [[ "$action" == "stop" ]]; then
    run_privileged systemctl reset-failed "$unit" 2>/dev/null || true
  fi
  log_ok "${target}: ${action} complete"
}

cmd_logs() {
  local target="$1"
  local lines="${2:-80}"
  local follow="${3:-0}"
  _service_exists_or_die "$target"

  local row kind quad unit
  row="$(manifest_q ".services[] | select(.name == \"${target}\") | [.kind, (.quadlet // \"\")] | join(\"\\u001f\")")"
  IFS=$'\x1f' read -r kind quad <<<"$row"
  unit="$(unit_name_for_svc "$target" "$kind" "$quad")"

  local -a jcmd=(journalctl -u "$unit" -n "$lines" --no-pager)
  ((follow == 1)) && jcmd+=(-f)
  "${jcmd[@]}" 2>&1 | highlight_stream || true
}
