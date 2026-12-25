# Tailscale

The Proxmox host serves each guest as a Tailscale Service (its own tailnet name
and IP) and forwards to the guest's LAN address, so nothing changes on the LAN or
inside the guests. No subnet routes, see the top of `scripts/tailscale-setup.sh`
for why.

`hub` is the exception. It is a tailnet node of its own (`tag:homelab`), because
it has to call the Rex servers on my other machines. Join it once by hand with
the command at the top of `nix/hosts/hub.nix`.

- `serve.json`: what each service forwards. Export after a change with
  `tailscale serve get-config --all > tailscale/serve.json` on the host.
- `policy.hujson`: copy of the tailnet policy. Tailscale holds the live one.
- `scripts/tailscale-setup.sh`: host side, run on the host as root.
- `scripts/ssh-config.sh`: writes the homelab block of your `~/.ssh/config`.

## Adding a service

1. Define it in the admin console (Services, Define Service) with its TCP ports
   and the tag `tag:homelab-svc`. The policy then approves the host on its own.
2. Add it to `serve.json` and the `svc:` list in `policy.hujson`, paste the
   policy into the admin console, and run `scripts/tailscale-setup.sh`.
3. Re-run `scripts/ssh-config.sh` on your machine.

If the console shows the service with 0 hosts, the host advertised it before
the definition existed. Run `tailscale serve drain svc:<name>` and then
`tailscale serve advertise svc:<name>` on the host.

The first HTTPS request to a new name can time out while Tailscale gets its
certificate. Retry after a few seconds.
