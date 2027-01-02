#!/usr/bin/env bash
# String-aware POSIX awk JSONC stripper, jq manifest loader, and safe {{KEY}} renderer.

# Read externally by bin/boxd
# shellcheck disable=SC2034
MANIFEST_REL=""
MANIFEST_JSON=""

require_tools() {
  local tool
  local -a missing=()
  for tool in "$@"; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
  done
  if ((${#missing[@]} > 0)); then
    die "Missing required tool(s): ${missing[*]}"
  fi
}

strip_jsonc() {
  local src="$1"
  [[ -f "$src" ]] || die "JSONC file not found: $src"

  local raw_json
  raw_json="$(awk '
    { buf = buf (NR > 1 ? "\n" : "") $0 }
    END {
      n = length(buf)
      out = ""
      in_str = 0
      esc = 0
      i = 1
      while (i <= n) {
        c = substr(buf, i, 1)
        if (in_str) {
          out = out c
          if (esc) {
            esc = 0
          } else if (c == "\\") {
            esc = 1
          } else if (c == "\"") {
            in_str = 0
          }
          i++
        } else if (c == "\"") {
          in_str = 1
          out = out c
          i++
        } else if (c == "/" && i < n && substr(buf, i + 1, 1) == "/") {
          i += 2
          while (i <= n && substr(buf, i, 1) != "\n") {
            i++
          }
        } else if (c == "/" && i < n && substr(buf, i + 1, 1) == "*") {
          i += 2
          closed = 0
          while (i < n) {
            if (substr(buf, i, 2) == "*/") {
              i += 2
              closed = 1
              break
            }
            i++
          }
          if (!closed) {
            print "Unterminated /* comment in JSONC" > "/dev/stderr"
            exit 2
          }
        } else {
          out = out c
          i++
        }
      }

      n = length(out)
      final = ""
      in_str = 0
      esc = 0
      i = 1
      while (i <= n) {
        c = substr(out, i, 1)
        if (in_str) {
          final = final c
          if (esc) {
            esc = 0
          } else if (c == "\\") {
            esc = 1
          } else if (c == "\"") {
            in_str = 0
          }
          i++
        } else if (c == "\"") {
          in_str = 1
          final = final c
          i++
        } else if (c == ",") {
          j = i + 1
          while (j <= n) {
            ws = substr(out, j, 1)
            if (ws == " " || ws == "\t" || ws == "\r" || ws == "\n") {
              j++
            } else {
              break
            }
          }
          nxt = (j <= n) ? substr(out, j, 1) : ""
          if (nxt == "}" || nxt == "]") {
            i++
            continue
          }
          final = final c
          i++
        } else {
          final = final c
          i++
        }
      }
      printf "%s\n", final
    }
  ' "$src")" || die "Failed stripping comments from JSONC: $src"

  jq -e . <<<"$raw_json" 2>/dev/null || die "Invalid JSON syntax after stripping comments in: $src"
}

manifest_q() {
  jq -r "$1" <<<"$MANIFEST_JSON"
}

_validate_manifest() {
  local src="$1"
  local json="$2"
  local err=""
  err="$(jq -r '
    if (has("host") and has("paths") and has("firewall") and has("services")) | not then
      "missing required top-level key (host, paths, firewall, or services)"
    elif ([.host.name, .host.public_ip, .host.tailscale_ip, .host.ssh_user, .host.state_root] | any(. == null or . == "")) then
      "host object missing required field (name, public_ip, tailscale_ip, ssh_user, or state_root)"
    elif ([.paths.quadlet_dir, .paths.sysctl_conf, .paths.journald_conf] | any(. == null or . == "")) then
      "paths object missing required field (quadlet_dir, sysctl_conf, or journald_conf)"
    elif ([.firewall.zone, .firewall.ports] | any(. == null)) then
      "firewall object missing zone or ports"
    else
      ([.services[] |
        if ((.name // "") == "" or (.kind // "") == "" or (.mode // "") == "" or (.role // "") == "") then
          "service entry missing name, kind, mode, or role"
        elif ((.kind == "pod" or .kind == "container") and ((.quadlet // "") == "")) then
          "service \(.name) missing quadlet path"
        elif (.kind == "container" and ((.image // "") == "")) then
          "container \(.name) missing image"
        else empty end
      ] | first // "")
    end
  ' <<<"$json")"
  if [[ -n "$err" ]]; then
    die "Invalid manifest ${src##*/}: ${err}"
  fi
}

load_manifest() {
  local repo_root="$1"
  local host_arg="${2:-}"
  local hosts_dir="${repo_root}/hosts"

  local -a candidates=()
  local f
  while IFS= read -r f; do
    candidates+=("$f")
  done < <(find "$hosts_dir" -maxdepth 1 -type f -name '*.jsonc' ! -name '*.example.jsonc' | sort)

  ((${#candidates[@]} > 0)) || die "No host .jsonc manifests found in ${hosts_dir} (copy a *.example.jsonc template first)"

  local chosen=""
  if [[ -n "$host_arg" ]]; then
    chosen="${hosts_dir}/${host_arg}.jsonc"
    [[ -f "$chosen" ]] || die "Host manifest not found: ${chosen} (note: copy *.example.jsonc to ${host_arg}.jsonc first)"
  else
    local short_host
    short_host="$(hostname -s)"
    local cand cand_json cand_name cand_stem
    for cand in "${candidates[@]}"; do
      cand_json="$(strip_jsonc "$cand")"
      cand_name="$(jq -r '.host.name // empty' <<<"$cand_json")"
      cand_stem="$(basename "$cand" .jsonc)"
      if [[ "$cand_name" == "$short_host" || "$cand_stem" == "$short_host" ]]; then
        chosen="$cand"
        MANIFEST_JSON="$cand_json"
        break
      fi
    done

    if [[ -z "$chosen" ]]; then
      if ((${#candidates[@]} == 1)); then
        chosen="${candidates[0]}"
      else
        local -a stems=()
        for cand in "${candidates[@]}"; do
          stems+=("$(basename "$cand" .jsonc)")
        done
        die "Cannot auto-detect host for '${short_host}'. Specify --host (${stems[*]})."
      fi
    fi
  fi

  if [[ -z "$MANIFEST_JSON" ]]; then
    MANIFEST_JSON="$(strip_jsonc "$chosen")"
  fi
  _validate_manifest "$chosen" "$MANIFEST_JSON"

  MANIFEST_REL="${chosen#"${repo_root}"/}"
}

emit_template_vars() {
  local svc_name="${1:-}"
  jq -r --arg svc "$svc_name" '
    def svc_key: (.name | gsub("[^A-Za-z0-9_]"; "_") | ascii_upcase);
    def svc_port: (.vars.PORT // .loopback_port // .proxy_port // null);
    {
      HOST_NAME: (.host.name | tostring),
      PUBLIC_IP: (.host.public_ip | tostring),
      TAILSCALE_IP: (.host.tailscale_ip | tostring),
      SSH_USER: (.host.ssh_user | tostring),
      STATE_ROOT: (.host.state_root | tostring),
      DOMAIN: ((.host.domain // "\(.host.public_ip).sslip.io") | tostring)
    }
    + ([.services[] |
        (svc_key) as $k |
        (svc_port) as $p |
        if $p != null then { "\($k)_PORT": ($p | tostring) } else {} end
      ] | add // {})
    + ((.vars // {}) | with_entries(.value |= tostring))
    + (if (.swap.mode // "none") == "zswap" then {
        ZSWAP_COMPRESSOR: ((.swap.compressor // "zstd") | tostring),
        ZSWAP_ZPOOL: ((.swap.zpool // "zsmalloc") | tostring),
        ZSWAP_MAX_POOL_PCT: ((.swap.max_pool_percent // 30) | tostring),
        ZSWAP_ACCEPT_PCT: ((.swap.accept_threshold_percent // 90) | tostring),
        ZSWAP_SHRINKER: ((.swap.shrinker_enabled // "Y") | tostring)
      } else {} end)
    + (if $svc != "" then
        ((first(.services[] | select(.name == $svc)) // {}) |
          (svc_port) as $sp |
          (if has("image") then {IMAGE: (.image | tostring)} else {} end)
          + (if has("secret_file") then {SECRET_FILE: (.secret_file | tostring)} else {} end)
          + (if $sp != null then {PORT: ($sp | tostring)} else {} end)
          + ((.vars // {}) | with_entries(.value |= tostring))
        )
      else {} end)
    | to_entries[]
    | "\(.key)\t\(.value)"
  ' <<<"$MANIFEST_JSON"
}

render_template() {
  local src="$1"
  local dst="$2"
  local svc_name="${3:-}"
  [[ -f "$src" ]] || die "Missing template file: $src"

  local vars_file
  vars_file="$(mktemp)"
  emit_template_vars "$svc_name" > "$vars_file"
  [[ -s "$vars_file" ]] || { rm -f -- "$vars_file"; die "Empty template variable table for ${src}"; }

  mkdir -p -- "$(dirname "$dst")"
  local rc=0
  awk -v vf="$vars_file" -v src_name="$src" '
    BEGIN {
      while ((getline kv < vf) > 0) {
        tab = index(kv, "\t")
        if (tab > 1) {
          k = substr(kv, 1, tab - 1)
          v = substr(kv, tab + 1)
          vars[k] = v
        }
      }
      close(vf)
    }
    {
      line = $0
      out = ""
      while (match(line, /\{\{[A-Za-z0-9_]+\}\}/)) {
        prefix = substr(line, 1, RSTART - 1)
        key = substr(line, RSTART + 2, RLENGTH - 4)
        if (!(key in vars)) {
          printf("Unresolved placeholder {{%s}} in %s:%d\n", key, src_name, NR) > "/dev/stderr"
          exit 2
        }
        out = out prefix vars[key]
        line = substr(line, RSTART + RLENGTH)
      }
      print out line
    }
  ' "$src" > "$dst" || rc=$?

  rm -f -- "$vars_file"
  if ((rc != 0)); then
    rm -f -- "$dst"
    die "Template rendering failed for ${src}"
  fi
}

stage_all() {
  local repo_root="$1"
  local stage_dir="$2"

  local svc_name qrel src base
  while IFS=$'\x1f' read -r svc_name qrel; do
    [[ -n "$svc_name" ]] || continue
    src="${repo_root}/srv/${qrel}"
    base="$(basename "$qrel")"
    render_template "$src" "${stage_dir}/quadlets/${base}" "$svc_name"
  done < <(manifest_q '.services[] | select(.kind == "pod" or .kind == "container") | [.name, .quadlet] | join("\u001f")')

  local cfg_rel
  while IFS=$'\x1f' read -r svc_name cfg_rel; do
    [[ -n "$svc_name" ]] || continue
    src="${repo_root}/srv/${cfg_rel}"
    render_template "$src" "${stage_dir}/${cfg_rel}" "$svc_name"
  done < <(manifest_q '.services[] | select(.config? != null and .config != "") | [.name, .config] | join("\u001f")')

  # Backwards compatibility if a caddy host service omits explicit "config"
  if [[ ! -f "${stage_dir}/caddy/Caddyfile" ]] && manifest_q '.services[] | select(.name == "caddy") | .name' | grep -qx 'caddy'; then
    render_template "${repo_root}/srv/caddy/Caddyfile" "${stage_dir}/caddy/Caddyfile" "caddy"
  fi

  local sys_file
  for sys_file in hardening.sysctl journald.conf; do
    render_template "${repo_root}/sys/${sys_file}" "${stage_dir}/sys/${sys_file}"
  done

  if [[ "$(manifest_q '.swap.mode // "none"')" == "zswap" ]]; then
    render_template "${repo_root}/sys/zswap.modules" "${stage_dir}/sys/zswap.modules"
    render_template "${repo_root}/sys/zswap.service" "${stage_dir}/sys/zswap.service"
  fi

  local nvim_dst editor_dst
  nvim_dst="$(manifest_q '.paths.nvim_dir // empty')"
  editor_dst="$(manifest_q '.paths.editor_profile // empty')"
  if [[ -n "$nvim_dst" && -d "${repo_root}/sys/nvim" ]]; then
    mkdir -p -- "${stage_dir}/nvim"
    cp -R "${repo_root}/sys/nvim/." "${stage_dir}/nvim/"
  fi
  if [[ -n "$editor_dst" && -f "${repo_root}/sys/editor.profile" ]]; then
    mkdir -p -- "${stage_dir}/sys"
    cp -- "${repo_root}/sys/editor.profile" "${stage_dir}/sys/editor.profile"
  fi
}
