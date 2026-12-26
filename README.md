# homelab-core

Infrastructure as code for my home server. One small box runs everything: DNS, a
shared Postgres instance, object storage, a password vault, a remote desktop and
CI runners, with public sites behind a Cloudflare tunnel.

The repo is public; the env is encrypted with SOPS + age.

Licensed under [MIT](LICENSE). See [third-party notices](THIRD_PARTY_NOTICES.md)
and the [roadmap](ROADMAP.md).

## Hardware

- Lenovo ThinkCentre M720q (Tiny)
- Intel i5-9500T (6 cores, VT-x/VT-d)
- 16GB RAM
- 256GB SSD (single disk for now, no redundancy by choice)

## The shape of it

One physical box running Proxmox VE. Every service lives in its own LXC
container, most of them NixOS. cloudflared exposes the public sites.

```
Internet
   |
Cloudflare edge (terminates public TLS)
   |  tunnel
cloudflared (LXC)
   |  HTTP to the service's LAN IP
garage / vaultwarden / proxmox
```

## Guest layout and RAM budget

About 13GB of always-on service guests out of 16GB total, plus workbox (CT 120,
6 vCPU, 14GB limit, Ubuntu desktop), which also starts on boot and takes most of
the rest:

| Guest        | Type | vCPU | RAM    | Role                                 |
|--------------|------|------|--------|--------------------------------------|
| Proxmox host | -    | -    | ~2GB   | hypervisor                           |
| pihole       | LXC  | 1    | 0.375GB| LAN DNS + ad blocking, static IP     |
| postgres     | LXC  | 2    | 0.5GB  | NixOS Postgres service               |
| cloudflared  | LXC  | 1    | 0.25GB | Cloudflare tunnel                    |
| garage       | LXC  | 2    | 0.5GB  | S3 + static asset hosting            |
| vaultwarden  | LXC  | 1    | 0.375GB| Bitwarden-compatible password vault  |
| ci           | LXC  | 4    | 4GB    | GitHub Actions runners (NixOS)       |
| hub          | LXC  | 4    | 4GB    | AI coding sessions through Rex       |
| knot         | LXC  | 2    | 1GB    | Tangled knot, git server             |

Actual idle usage sits well under most of these `dedicated` figures.

On-demand guests, not autostarted, so ~0 RAM at rest; start one when you need it:

| Guest             | Type | vCPU | RAM | Role                       |
|-------------------|------|------|-----|----------------------------|
| admin             | LXC  | 2    | 1GB | NixOS break-glass shell    |
| ai                | LXC  | 2    | 2GB | NixOS AI sandbox, isolated |

A few GB of SSD swap (or zram, `vm.swappiness=10`) absorbs overcommit, but don't
let latency-sensitive boxes like postgres actually swap.

## Network

Wired gigabit ethernet into a Fritz!Box. LAN is `192.168.178.0/24`, gateway
`192.168.178.1`. The Proxmox host is pinned to `192.168.178.100` (set in the
install answer file, Layer 0-1, not by OpenTofu).

| Address           | Host                                        |
|-------------------|---------------------------------------------|
| `.1`              | router (Fritz!Box)                          |
| `.100`            | Proxmox host                                |
| `.101`            | pihole (LXC)                                |
| `.102`            | postgres (LXC)                              |
| `.103`            | cloudflared (LXC)                           |
| `.105`            | admin (LXC, NixOS) - break-glass shell      |
| `.107`            | ci (LXC, NixOS) - CI runners                |
| `.108`            | hub (LXC, NixOS) - AI coding sessions       |
| `.109`            | garage (LXC, NixOS) - S3 + static hosting   |
| `.110`            | knot (LXC, NixOS) - Tangled git server      |
| `.112`            | vaultwarden (LXC, NixOS) - password vault   |
| `.120`            | workbox (LXC, Ubuntu) - remote desktop      |

The `ai` sandbox is deliberately **not** on this LAN. It lives alone on an
internal NAT bridge (`vmbr1`, `10.10.10.0/24`, the box at `10.10.10.10`) so the
host can give it internet but block the LAN and other guests. See `nix/README.md`.

Two Fritz!Box-side steps once Pi-hole is up: reserve `.100` for the host in the
DHCP table (so the box keeps its address), and point the Fritz!Box DNS at the
Pi-hole IP so the whole LAN uses it.

The home Wi-Fi is set up as a host-only fallback uplink via
`bootstrap/host-network/wifi-setup.sh` (SSID + PSK from the env). The wired link
stays primary, since Wi-Fi can't bridge the guest network.

### Remote access (Tailscale)

The Proxmox host and `hub` are the only tailnet nodes here. The host serves the
guests below as Tailscale Services with their own tailnet names, and forwards to
their LAN addresses. With Tailscale on, `https://vaultwarden.<tailnet>.ts.net` or
`ssh pihole.internal` work from any network. The Proxmox UI is on
`https://proxmox.<tailnet>.ts.net`, and the hub's Rex server on
`http://hub.<tailnet>.ts.net:7297`.

| Service       | Endpoints                                   |
|---------------|---------------------------------------------|
| `pihole`      | HTTPS (web UI), SSH                         |
| `vaultwarden` | HTTPS, SSH                                  |
| `garage`      | HTTPS 443 (S3 API), HTTPS 3902 (web), SSH   |
| `workbox`     | VNC 5901, SSH                               |
| `postgres`    | 5432, SSH                                   |
| `cloudflared` | SSH                                         |
| `admin`       | SSH                                         |
| `knot`        | HTTPS, git over SSH 2222, SSH               |

`ai` has no service. Reach it with `ssh proxmox` and `pct enter 106`. Setup and
how to add a service are in `tailscale/README.md`.

## Decisions made (and why)

- **Proxmox over bare metal.** Separate machines I can snapshot, reboot, and rebuild
  on their own. ~2GB host overhead; CPU cost is nil (hardware virt).
- **LXC for every service.** LXC idles at the RAM of its app, so a small box fits
  a lot of them.
- **LVM-thin, not ZFS.** Single disk, no redundancy goal, so ZFS's ARC would just
  cost 1-2GB of RAM. LVM-thin is ~0 overhead and still snapshots.
- **Services are NixOS LXCs.** `nixos-rebuild` installs and runs them (no hollow
  container). Secrets via sops-nix.
- **Admin + ai are NixOS LXCs, on-demand.** Tooling lives in containers,
  not on the host, so the hypervisor stays clean. None autostart, so they reserve no
  RAM. The host SSH + web console is the break-glass behind them.
- **AI sandbox isolated on the host.** Untrusted box (claude-code, codex, headless
  chromium): internet yes, LAN no, enforced on the host since the AI may have root
  in its own container. See `bootstrap/host-network/`.
- **Tailscale Services, no subnet routes.** `192.168.178.0/24` is the Fritz!Box
  default, so a LAN route collides with most networks I'd connect from. Services
  give every guest a tailnet address instead, with nothing installed in the guests.
  A route to `vmbr1` would also let `ai` reach the tailnet, so `vmbr1` drops
  anything aimed at `100.64.0.0/10`.
- **Nix hosts share modules.** `base.nix` + `dev.nix` + `sops.nix`; each host is a
  short file. AI CLIs track `nixpkgs-unstable`, the rest stays on stable.
- **Cloudflare owns public TLS, internal leg is HTTP.** Avoids TLS-in-TLS; the tunnel
  is already encrypted.
- **Public repo, secrets via SOPS + age.** Secrets are age-encrypted so public
  ciphertext is fine. The age key is the one out-of-band secret. gitleaks
  pre-commit guards against plaintext leaks.

## Layers

This repo is built in layers. The USB only owns the bottom two; everything above
lives here in git and is applied by a tool, so a rebuild is reflash + apply.

- **Layer 0-1: bare-metal install** (`bootstrap/`). Proxmox unattended install
  from a baked answer file, plus a tiny first-boot script that installs git and
  pulls this repo.
- **Layer 2: guests** (`tofu/`). OpenTofu + the bpg/proxmox provider declares the
  LXCs.
- **NixOS hosts** (`nix/`). `scripts/apply-nixos.sh` runs `nixos-rebuild` inside
  each NixOS guest.

See each directory's README for detail.

## Bootstrap and secrets

The repo is public, so cloning needs no credential. The only secret a fresh box
needs is the age private key. After the USB install:

1. SSH into the host at `192.168.178.100`, clone the repo.
2. Run `bootstrap/bootstrap.sh`. It reads the age key from a silent prompt (not a
   command argument, so it never hits shell history or `ps`), installs it where
   sops looks, checks it can decrypt, then applies the guests and NixOS hosts
   detached.
3. Disconnect. The pipeline finishes on its own.

Reinstalling is reflash the stock USB, paste the age key once, done. The age key
lives only on the box and in your own backup. It is the single root secret:
everything else lives encrypted in the env and is unlocked by it. See `secrets/`
for the SOPS layout.

## Validation

`make validate` runs the checks (each skips if its tool is missing): `tofu
validate` + `fmt`, `nix flake check`, `shellcheck`, and `actionlint`. CI runs
the full set on every push (`.github/workflows/validate.yml`), including the Nix
on a runner that has `nix`.
