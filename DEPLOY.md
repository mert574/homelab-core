# Deploy runbook

The single, ordered checklist to stand this up. Per-directory READMEs have the
detail; this is the sequence and the manual bits. Nothing here is auto-run yet.

## 0. Off-box prerequisites

- [ ] GitHub **PAT** (repo scope) for the self-hosted runners -> `GITHUB_RUNNER_TOKEN`, `GIT_HTTP_TOKEN`
- [ ] Cloudflare **tunnel** created (`cloudflared tunnel create`) -> creds JSON saved as `secrets/cloudflared.creds.enc`
- [ ] **age key**: `age-keygen -o age.key`; put the public key in `.sops.yaml` (`master`)
- [ ] Confirm the **domain** + DNS is on Cloudflare (`mert574.dev`)
- [ ] Confirm the M720q actually has a **Wi-Fi card** (for the fallback uplink)

## 1. Host install (Layer 0-1)

- [ ] Build the unattended Proxmox USB (`bootstrap/build-iso.sh`) - see `bootstrap/`
- [ ] Host pinned to `192.168.178.100/24`, filesystem **LVM-thin**
- [ ] No API token step: tofu logs in as `root@pam` with the baked install password
      (`providers.tf`), so this is hands-off
- [ ] Templates are fetched by `bootstrap.sh` (`ensure_templates`): Debian LXC via
      `pveam`, NixOS LXC built with nixos-generators
- [ ] `bootstrap/host-network/install.sh` runs from the bootstrap (vmbr1 for the ai box)
- [ ] `bootstrap/host-network/wifi-setup.sh` with `WIFI_IFACE` set - only if you want the
      Wi-Fi fallback uplink (not run by the bootstrap)
- [ ] (optional) host swap + `vm.swappiness=10` buffer

## 2. Secrets

- [ ] `cp secrets/homelab.env.example secrets/homelab.env`, fill every `REPLACE`
- [ ] `sops --encrypt secrets/homelab.env > secrets/homelab.enc.env`; delete the plaintext
- [ ] The bootstrap installs the master age key on every host (one key, no per-host
      recipients) at `/var/lib/sops-nix/key.txt`
- [ ] `VAULTWARDEN_ADMIN_TOKEN` in the env gates the Vaultwarden `/admin` panel
      (`openssl rand -base64 48`, or an argon2 hash from `vaultwarden hash`)

## 3. Guests (Layer 2, tofu)

- [ ] Runs from `bootstrap.sh` (tofu init/apply). No `terraform.tfvars`: the creds come
      from the sops env as `TF_VAR_*` (`pve_password`, `ct_root_password`, `ssh_public_key`)
- [ ] SSH key is already set in `nix/modules/base.nix` (the homelab key)
- [ ] Ensure the encrypted service files exist before running `apply-nixos.sh`;
      it configures all NixOS guests, including `cloudflared`

## 4. NixOS hosts

- [ ] LAN names come from one file, `nix/lan-hosts`. NixOS guests include it via
      `networking.extraHosts`; `scripts/inject-hosts.sh` (run by the bootstrap) spreads
      it to the Proxmox host and the Debian LXCs. Re-run it after editing the file.
- [ ] `scripts/apply-nixos.sh` configures every NixOS guest (nixos-rebuild inside
      each via pct). The bootstrap runs it; run it by hand to re-apply after edits.
- [ ] First-boot check: if a box has no IP, set `proxmoxLXC.manageNetwork` (see `nix/README.md`)
- [ ] **garage** layout, the nix-cache and blog buckets, their aliases/website and
      the nix-cache/blog CI write keys are set up automatically by the `garage-setup`
      service in `nix/hosts/garage.nix` (`scripts/garage-setup.sh`). SPA hosts can get
      a Caddy layer in front of Garage's web port that turns deep-route 404s into
      `index.html` (200); add the host to `spaHosts` there.
- [x] **Nix binary cache (Garage)**: re-applies pull host closures prebuilt from
      `http://nix-cache.garage.internal:3902` instead of rebuilding on each box
      (a cache miss / unreachable cache still builds locally — `fallback = true`).
      Done:
  - signing keypair generated; public key `nix-cache:4PcFYVVhXuMebUpZjPR2BZTWYs+ZtJUPgZNEnYguWyA=`
    is in `nix/modules/base.nix` (`trusted-public-keys` + the substituter, now
    enabled); secret half is the sops `NIX_CACHE_SIGNING_KEY` and the GitHub secret
    of the same name.
  - `NIX_CACHE_S3_ACCESS_KEY` / `NIX_CACHE_S3_SECRET_KEY` are in the sops env and set
    as GitHub secrets.
  - bucket populated by pushing closures from the Proxmox host (real committed
    secrets → closures match the CTs): `nix copy --to
    's3://nix-cache?endpoint=http://192.168.178.109:3900&region=eu-central&secret-key=<keyfile>'`
    with `AWS_ACCESS_KEY_ID/SECRET` = the NIX_CACHE_S3 values.
  - CI pushes on its own from the `ci` box once the repo variable
    `HOMELAB_RUNNER=true` is set.
- [ ] **ci** registers its runners (`nix/hosts/ci.nix`) with `GITHUB_RUNNER_TOKEN`,
      so that PAT needs admin access to every repo listed there.
- [ ] **hub**: join it to the tailnet once with the command at the top of
      `nix/hosts/hub.nix` (it prints a login URL), then sign in to `claude` and
      `codex` as the `hub` user. Build `regent` into `/home/hub/.local/bin`
      (`go build ./cmd/regent` in its repo), `regent-tick.timer` fails every
      minute until it is there. `regent-bridge.service` answers Telegram messages
      about the sessions, it needs `~/.config/regent/telegram.toml` set up by hand.
      `regent-watch.service` passes the answer of a finished session to its parent.
      A new `regent` binary needs `systemctl restart regent-bridge regent-watch`
      because both keep running the old one. The notes clone in `~/.claude/knowledge` and
      the Codex hooks in `~/.codex/hooks.json` are set up by hand too, as the
      README in the clone's `_sync` folder says.
- [ ] **knot**: it compiles from source, so run `pct set 110 --memory 8192` before an
      apply that builds it and `pct set 110 --memory 1024` after. The
      nightly backup (§7) takes `/var/lib/knot` together with `/var/lib/knot-key/env`
      (the master key). The folder has the repos, the key opens the knot's signing keys.
- [ ] **Personal site (blog + portfolio, repo `mert574/blog`)**: bucket, aliases,
      website and the CI write key are all in code (`scripts/garage-setup.sh`,
      served at `mert574.dev` + `www`). Only the secret values and the runner are
      yours:
  - fill `BLOG_S3_ACCESS_KEY` / `BLOG_S3_SECRET_KEY` in the sops env AND as GitHub
    secrets on `mert574/blog` (same values: garage imports the key `blog`, CI pushes
    with them). id: 26 chars starting `GK`, secret: 64 hex (`openssl rand -hex 32`)
  - DNS route for `mert574.dev` + `www.mert574.dev` (in the cloudflared loop below)
  - the blog job runs on the `ci` box (`runs-on: homelab-blog`)
  - the build+push workflow (`astro build` -> `aws s3 sync` to the LAN S3 endpoint
    `http://192.168.178.109:3900`) lives in the `mert574/blog` repo, not here
- [ ] **cloudflared**: `cloudflared tunnel create homelab` -> save the creds JSON as
      `secrets/cloudflared.creds.enc`; put the tunnel UUID and your hostnames in
      `nix/hosts/cloudflared.nix`. Ingress is locally-managed there; the only
      per-hostname step in Cloudflare is a DNS route so the name resolves to the
      tunnel. Add a route per hostname (must be inside a zone whose nameservers
      point at Cloudflare):
  - `mert574.dev`: apex + `www` (personal site), `garage`, `proxmox`, `pw`
  - ```
    for h in mert574.dev www.mert574.dev \
             garage.mert574.dev proxmox.mert574.dev pw.mert574.dev; do
      cloudflared tunnel route dns homelab "$h"
    done
    ```
    (creates a proxied CNAME -> `<tunnel-uuid>.cfargotunnel.com`; the dashboard works too)
  - `garage` (S3 API) and `pw` (Vaultwarden) are public with app-level auth;
    **`proxmox` must sit behind Cloudflare Access** (Zero Trust -> Access ->
    Applications: one self-hosted app per hostname, e.g. an allow policy on your
    email). Access is dashboard/API-only here (no cloudflare TF provider), so
    it's a manual step, do it before the DNS route goes live to avoid exposing them
    unauthenticated.
  - **Do NOT put `pw` (Vaultwarden) behind Cloudflare Access** — the Access login
    interstitial breaks the Bitwarden mobile/browser API clients. It relies on its
    own auth instead; lock down `/admin` separately (see §6).
  - Note: routing S3 (`garage`) through Cloudflare's proxy caps request body size on
    the free plan (~100 MB) and rewrites headers; fine for small assets, not big
    multipart uploads. Use the LAN endpoint for those.

## 5. Router (Fritz!Box)

- [ ] Reserve `.100` for the host in DHCP
- [ ] Point the Fritz!Box DNS at the Pi-hole IP (`.101`)

## 6. Vaultwarden (password vault)

- [ ] Set `VAULTWARDEN_ADMIN_TOKEN` in the sops env (§2) and add the `pw.mert574.dev`
      tunnel route (§4). The service (`nix/hosts/vaultwarden.nix`) comes up with
      `apply-nixos.sh vaultwarden`; state lives at `/var/lib/vaultwarden` in CT 112.
- [ ] First account (signups are closed): open `https://pw.mert574.dev/admin`, log in
      with the admin token, **Invite User** for your own email. The invited email can
      then register at `https://pw.mert574.dev` even with `SIGNUPS_ALLOWED=false`.
      (No SMTP configured, so there's no invite email — just register that email
      directly after inviting it.) Enable 2FA on the account once you're in.
- [ ] Lock down `/admin` after setup: leave the token set but treat that URL as
      sensitive, or set `config.DISABLE_ADMIN_TOKEN = true` to turn the panel off
      entirely once you no longer need it (re-enable to invite more users).
- [ ] **Back up** `/var/lib/vaultwarden`, it *is* the vault. See §7.
- [ ] Optional: register a family member the same way (invite from `/admin`).

## 7. Backups (Vaultwarden and the knot)

`scripts/backup.sh` runs every night on the Proxmox host. It backs up both services
with restic to the folder `homelab-backup` on Google Drive and keeps 7 daily and 4
weekly backups. Everything is encrypted before it leaves the box.

**Keep these outside the house and outside Vaultwarden:**

- a copy of the age key or of `RESTIC_PASSWORD`
- the password of the Google account and its recovery codes

If the house is lost, the copies in Vaultwarden are inside the backup that they open.
Every way to restore needs the Google account.

A failed run sends a Telegram message through `regent notify` on the hub. The hub also
checks every day that the newest backup of each service is not older than 36 hours.
Nothing sends a message when the whole Proxmox box is off, because the hub runs on it.

### Setup

- [ ] On the Proxmox host run `/root/homelab-core/scripts/backup-setup.sh`. It installs
      restic, rclone and the timer, then prints the next step.
- [ ] Sign in from a computer with a browser. The command prints a `127.0.0.1` link to
      open. The token goes straight to `/root/.config/rclone/rclone.conf` on the
      Proxmox host:
      ```
      ssh -t -o ExitOnForwardFailure=yes -L 53682:127.0.0.1:53682 proxmox /root/homelab-core/scripts/backup-setup.sh login
      ```
- [ ] On the Proxmox host run `/root/homelab-core/scripts/backup-setup.sh init`. It
      creates the folder and the repository and turns the timer on. The folder is set by
      its id, so you can move it to any place in the Drive afterwards.
- [ ] Run the first backup with `systemctl start homelab-backup` and read
      `journalctl -u homelab-backup`.
- [ ] Then apply the hub (`scripts/apply-nixos.sh hub`). Before the first backup its age
      check would send a message every day.

The login uses rclone's shared Google client id. rclone says that it stops working at
some point. Then the nightly run fails and the message says that the repository on
Google Drive could not be opened. From then on it needs an
[own client id](https://rclone.org/drive/#making-your-own-client-id). With the scope
`drive.file` a new client id can't see the old backups. So that means a new repository.
The old one has to be read from a download (see the end of this section).

### Restore

On the Proxmox host in `/root/homelab-core`. List the backups and pick an id by date
and size. After a problem the newest one can be the bad one:

```
scripts/backup.sh restic snapshots
```

One with the tag `incomplete` misses files. Use it only when there is nothing better.

One file or folder, into a new folder:

```
scripts/backup.sh restic restore <id>:/run/homelab-backup/vaultwarden/var/lib/vaultwarden \
  --include /attachments --target /root/restore
```

Don't take `db.sqlite3` alone, the newest changes can be in the `-wal` file next to it.

A whole service. The old folder is moved away first, because an old `-wal` file would
damage the restored database. The block stops at the first error, so the CT only
starts when the restore worked:

```
(
  set -e
  systemctl stop homelab-backup.timer
  pct stop 112
  pct mount 112
  mv /var/lib/lxc/112/rootfs/var/lib/vaultwarden /var/lib/lxc/112/rootfs/var/lib/vaultwarden.old
  scripts/backup.sh restic restore <id>:/run/homelab-backup/vaultwarden --target /var/lib/lxc/112/rootfs
  pct unmount 112
  pct start 112
)
```

After an error the CT is still stopped and mounted. Before the next try remove the half
restored folder and move `vaultwarden.old` back.

For the knot use CT 110 and the path `/run/homelab-backup/knot`. Move both
`/var/lib/knot` and `/var/lib/knot-key` away first. The restore sets the owner by number.
In a CT that was built new the numbers can differ, so set the owner there and restart
the service:

```
pct exec 112 -- /run/current-system/sw/bin/chown -R vaultwarden:vaultwarden /var/lib/vaultwarden
pct exec 110 -- /run/current-system/sw/bin/chown -R knot:knot /var/lib/knot
```

`/var/lib/knot-key` stays with root.

When the service works again, start the timer with `systemctl start homelab-backup.timer`.

### Rebuilt host

The new services start empty. Nightly backups of that would push the good ones out, so
the timer stays off until you say that the data is back:

1. Run `backup-setup.sh` and sign in with the same Google account, as in the setup.
   Don't run `init`.
2. Open the folder `homelab-backup` on the Google Drive website. Its id is the last part
   of the address. Run `backup-setup.sh folder <id>`. It finds the old backups and leaves
   the timer off. Don't start `homelab-backup` by hand either.
3. Restore both services.
4. Run `/root/homelab-core/scripts/backup-setup.sh restored`. It turns the timer on.

If the login can't see the old backups, download the folder `homelab-backup` from the Google Drive
website. A big folder comes as several zips, unpack all of them into one folder. Then
put `BACKUP_REPOSITORY=/path/to/homelab-backup` in front of `scripts/backup.sh`.

## Not yet verified (treat first boot as testing, not guaranteed)

- Nix configs pass `nix flake check` (eval) and CI builds every host toplevel, but
  they've never run on a real box; expect small runtime fixes, esp. the
  cloudflared sops template and the garage `_file` options.
- The Garage Nix cache is unverified until the machine is up. The `garage-setup`
  service's exact CLI calls (`layout assign/apply`, `bucket alias`, `key import`)
  may need tweaks against the pinned garage version, and the read path assumes
  Garage's web port matches `Host: nix-cache.garage.internal:3902` to the bucket alias
  with the port stripped (if it doesn't, alias the bucket `nix-cache.garage.internal:3902`
  or move the web serving to port 80).
- bpg provider attribute names can drift between versions; `tofu plan` will tell you.

_Vaultwarden (CT 112) has been deployed and verified end-to-end — service +
secret plumbing, `/alive` on LAN and public, and the web vault at
`pw.mert574.dev`. Note: a stale `NXDOMAIN` for a new tunnel hostname can linger
in Pi-hole/client caches; flush with `pihole restartdns` (or restart
`pihole-FTL`) and the client resolver if a fresh public name won't resolve._
