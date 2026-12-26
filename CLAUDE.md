# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Infrastructure as code for a single-box homelab: one Proxmox host running NixOS
LXCs for the services and a Cloudflare tunnel for public ingress. The repo is
public; secrets are
sops + age encrypted. See `README.md` for hardware, RAM budget, and the
decisions-made rationale; `DEPLOY.md` is the full from-scratch setup checklist.

## Architecture: three layers

1. **Layer 0-1, `bootstrap/`** - one-time bare-metal install (unattended
   Proxmox ISO + first-boot handoff). You don't touch this day to day; see
   `bootstrap/README.md` if rebuilding the box from scratch.
2. **Layer 2, `tofu/`** - OpenTofu (`bpg/proxmox` provider) declares every LXC,
   one `.tf` file per guest. State is local (`*.tfstate`, gitignored), not a
   remote backend.
3. **NixOS hosts, `nix/`** - each NixOS guest's config, applied with
   `scripts/apply-nixos.sh`.

**Nothing applies automatically.** A push changes nothing on the box. tofu and
the NixOS hosts are applied by hand, from the Proxmox host, not from a dev
machine.

## Host model

- Each service gets its own always-on NixOS LXC (`postgres`, `cloudflared`,
  `garage`, `vaultwarden`).
- `ci` (CT 107) runs one GitHub Actions runner per repo (`runs-on: homelab-core`,
  `runs-on: homelab-blog`). Jobs run on the host, no Docker. It's meant to host
  a Tangled spindle once the repos move off GitHub.
- `hub` (CT 108) starts and steers AI coding sessions through Rex. It runs as the
  `hub` user (no sudo) and is a tailnet node of its own. `claude` and `codex` come
  from their official installers, updated daily by `ai-clis.service`.
  `regent-tick.timer` runs `regent job tick` every minute for the scheduled jobs.
  The `regent` binary is built by hand into `/home/hub/.local/bin`.
  `regent-bridge.service` answers Telegram messages about the sessions, its
  `~/.config/regent/telegram.toml` is set up by hand. `regent-watch.service` passes
  the answer of a finished session to its parent. A new `regent` binary needs
  `systemctl restart regent-bridge regent-watch` because both keep running the old one.
  `notes-sync.timer` and `notes-bundle.timer` sync and back up the notes clone
  in the home of `hub`. The clone and `~/.codex/hooks.json` are set up by hand.
- `knot` (CT 110) is a Tangled knot, the git server behind repos on tangled.org.
  It gets no sops key and is no tailnet node, because it is meant to face the
  internet. It is not public yet. The Proxmox host serves it on the tailnet as
  the Tailscale Service `knot`, like the other guests. Its master key is made on
  the box (`/var/lib/knot-key/env`).
- `workbox` (CT 120) is an Ubuntu LXC desktop (VNC on 5901), not NixOS. tofu
  manages the container itself; the raw `lxc.*` lines (kvm, sound, apparmor) are
  host config the provider can't see, kept in `/etc/pve/lxc/120.conf`.
- `admin` and `ai` are on-demand NixOS LXCs, not autostarted; start them by
  hand when needed (`pct start <vmid>` from the Proxmox host).
- `ai` sits alone on an isolated bridge (`vmbr1`, `10.10.10.0/24`): internet
  out, no LAN in, host-enforced since it's the untrusted sandbox. It's the one
  host missing from `nix/lan-hosts`.
- Adding or removing a NixOS host touches several places that nothing keeps in
  sync automatically: `nix/hosts/<name>.nix`, `flake.nix`'s
  `nixosConfigurations`, the matching `tofu/<name>.tf` (+ its IP variable in
  `tofu/variables.tf`), `scripts/apply-nixos.sh`'s `hosts` array, `nix/lan-hosts`,
  and the host-list lines in `.github/workflows/validate.yml`. Grep for the old
  name across the repo before considering a host fully removed.

## Secrets

- sops + age. The one root secret is the age private key; it lives only on the
  Proxmox host (`/root/.config/sops/age/keys.txt`) and the owner's own backup,
  never in git.
- The main dotenv (`secrets/homelab.enc.env`) has every value quoted
  (`KEY="value"`). Anything that reads it must strip the quotes itself -
  `scripts/load-env.sh` is the reference implementation. Never load it with
  `eval` or a plain `source` assumption: values contain spaces (the SSH key)
  and `=` signs, and a parser that exports the raw value ships the quotes into
  the value (breaks consumers like the Proxmox provider's password).
- To just read a value: `sops -d secrets/homelab.enc.env`.

## Backups

- `homelab-backup.timer` on the Proxmox host runs `scripts/backup.sh` every night. It
  backs up Vaultwarden and the knot with restic to Google Drive from temporary LVM
  snapshots. `scripts/backup-setup.sh` installs it, setup and restore are in `DEPLOY.md` §7.
- A failed run sends a Telegram message through the hub. `backup-age.timer` on the hub sends
  one when the newest backup is older than 36 hours. The hub only gets the times, never the
  restic password or the Google token.

## Networking

- LAN is `192.168.178.0/24`. `nix/lan-hosts` is the single source of truth for
  `.internal` names: NixOS guests get it via `networking.extraHosts`,
  everything else via `scripts/inject-hosts.sh`, and Pi-hole serves the same
  records as DNS (`scripts/pihole-setup.sh`).
- Remote access is Tailscale: the Proxmox host serves the guests as Tailscale
  Services, no subnet routes. See `tailscale/README.md`. The tailnet name is
  kept out of this public repo.
- Public ingress: Cloudflare tunnel (`cloudflared` LXC) terminates TLS, then
  hits a LAN IP:port directly. All of this is declared in `nix/hosts/cloudflared.nix`.
  The only manual Cloudflare-side steps are a DNS route per hostname
  (`cloudflared tunnel route dns`) and, for admin-only surfaces, a Cloudflare
  Access application - both are dashboard/API state, not in this repo, and
  don't get cleaned up just by removing the ingress line.

## Commands

- `make validate` runs everything CI runs: `tofu fmt -check` + `tofu validate`,
  `nix flake check`, shellcheck on every `.sh`, and actionlint. Each step skips
  with a note if its tool isn't installed, so it degrades gracefully locally.
- Individual pieces: `make tofu`, `make nix`, `make sh`, `make ci`.
- Apply a NixOS host, run on the Proxmox host as root:
  `scripts/apply-nixos.sh <hostname>` (no args applies all of them). It tars
  the repo and runs `nixos-rebuild switch` inside the container over
  `pct exec`. The repo copy it tars is whatever's checked out on the Proxmox
  host (commonly `/root/homelab-core`), not wherever you're editing - `git
  pull` it (or sync your edits over) before applying, it's a plain clone that
  nothing auto-updates.
- tofu, also run on the Proxmox host as root: `. scripts/load-env.sh`, then
  `tofu -chdir=tofu plan|apply`. Prefer scoping with `-target` unless you
  specifically want to reconcile every host: on-demand/always-on guests can be
  in a different power state than declared, which an untargeted apply will
  "fix" by stopping or starting them.
