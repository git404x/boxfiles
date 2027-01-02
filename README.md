# boxfiles

Declarative Podman Quadlet and host configuration manager (`boxd`) modeled after a Nix flake layout. Pure Bash + `jq` + POSIX `awk` with zero runtime dependencies.

## Layout

```text
boxfiles/
├── bin/boxd           # CLI entrypoint & safe ~/.local/bin installer
├── hosts/             # JSONC host manifests (*.example.jsonc tracked; *.jsonc gitignored)
├── lib/               # Core modules (cmd, jsonc, log, tui)
├── nvim/              # Lightweight zero-NodeJS modular Neovim config (synced to /etc/xdg/nvim)
├── srv/<service>/     # Parameterized Quadlets & Caddyfile templates
├── sys/               # Kernel hardening sysctls, zswap units, journald caps, & editor profile
└── logs/              # Auto-pruned plain-text execution logs (<=15)
```

## Architecture

- **Values separated from templates:** Host IPs, resource caps, swap mode, firewall ports, and cleanup paths live in `hosts/<name>.jsonc`; `srv/` and `sys/` contain only pure `{{VAR}}` templates.
- **Least-privilege execution:** `boxd` refuses `sudo boxd`. Manifest parsing, template rendering, `caddy validate`, and `diff` run unprivileged; `sudo` is requested only for syncing validated files to `/etc/` and reconciling `systemd` / `firewalld`.
- **Hardened containers:** Quadlets isolate internal services on `127.0.0.1` behind Caddy, enforce `ReadOnly=true`, `DropCapability=ALL`, `NoNewPrivileges=true`, tight memory/PID caps, SELinux `:Z`/:z labels, and `0600 root:root` secret `.env` files on the server.
- **On-demand heavy UIs:** Services marked `"mode": "ondemand"` (`StartWithPod=false`, e.g. `headplane`) stay off at `0 MB` until started via `boxd start <svc>`.
- **Compressed swap (`zswap` + VM sysctls):** Supports early-boot `zstd`/`zsmalloc` `zswap` with Linux `shrinker_enabled=Y` (LRU cold-page eviction to a backing swapfile without loop-device deadlocks) and optional legacy `zram` draining.

## Requirements

- Target host: `bash >= 4.4`, `jq`, `awk`, `systemd`, `podman` (`caddy` and `firewalld` when declared).
- Local workstation (optional): `bash`, `nvim` (`exrc` enabled to auto-load [`.nvim.lua`](.nvim.lua)).

## Quick Start

1. **Clone and link `boxd` locally (optional):**
   ```bash
   git clone https://github.com/git404x/boxfiles.git
   cd boxfiles
   ./bin/boxd install
   ```
   `boxd install` symlinks `~/.local/bin/boxd -> <repo>/bin/boxd` and adds `~/.local/bin` to `PATH` only on mutable shells—never modifying NixOS or Home-Manager-managed rc files.

2. **Create a host manifest (`hosts/*.jsonc` is gitignored):**
   ```bash
   cp hosts/oracle-e2.example.jsonc hosts/<hostname>.jsonc
   ```
   Fill in `host`, `services`, `firewall`, and `swap` values for your machine, and provision any declared `secret_file` (`0600 root:root`) paths under your `state_root` (e.g. `/srv/<svc>/*.env`).

3. **Sync to the server and apply:**
   ```bash
   scp -rp ../boxfiles <user>@<host>:~/boxfiles

   # On the target host:
   ~/boxfiles/bin/boxd install
   boxd diff
   boxd apply
   boxd doctor
   ```

## Commands

| Command | Purpose |
| :--- | :--- |
| `boxd` / `boxd tui` | Flicker-free live ANSI service dashboard |
| `boxd status` | Print non-interactive service/memory table |
| `boxd diff` | Preview unprivileged template diffs against live `/etc/` |
| `boxd apply` | Validate, sync `/etc/`, reconcile `systemd`, `zswap`, & `firewalld` |
| `boxd doctor` | Audit units, `0600` secrets, rootfs hardening, ports, & swap |
| `boxd clean [--dry-run]` | Remove declared clutter, prune Podman, & patch OS (`-y`, `--no-upgrade`) |
| `boxd start\|stop\|restart <svc>` | Toggle any declared service (e.g. `headplane`) |
| `boxd logs <svc> [-n N] [-f]` | Stream highlighted `journalctl` output |
| `boxd install\|uninstall` | Manage `~/.local/bin/boxd` symlink & non-invasive `PATH` hook |

Use `--host <name>` or `BOXD_HOST=<name>` to select a manifest explicitly when `hostname -s` differs.

## Included Templates (`srv/`)

- **`caddy`:** TLS reverse proxy serving public Let's Encrypt HTTPS (`*.{{DOMAIN}}`).
- **`headscale` / `headplane`:** Shared-loopback Quadlet pod with `headplane` kept off on-demand.
- **`conduit`:** Read-only Matrix homeserver on loopback `:6167` (public HTTPS via Caddy).
- **`mumble-server`:** Hardened UDP+TCP voice server (`:64738`) running unprivileged (`UID/GID 10000`).
- **`metroserver`:** Read-only Metrolist listen-together WebSocket backend on loopback and Tailscale IP (`:9090`).
- **`streamxbot`:** Hardened music API container on loopback and Tailscale IP (`:8000`).
