# Tailscale

The Proxmox host serves each guest as a Tailscale Service (its own tailnet name
and IP) and forwards to the guest's LAN address, so nothing changes on the LAN or
inside the guests. No subnet routes, see the top of `scripts/tailscale-setup.sh`
for why.

`hub` is the exception. It is a tailnet node of its own (`tag:homelab`), because
it has to call the Rex servers on my other machines. Join it once by hand with
the command at the top of `nix/hosts/hub.nix`.

- `serve.json`: what each service forwards. A `tcp://` target is a plain TCP
  forward, an `http://` target is HTTPS on that port in front of it.
- `policy.hujson`: the tailnet policy. `scripts/tailscale-api.sh policy` sends
  it to Tailscale.
- `scripts/tailscale-api.sh`: the admin console side, through the API. It needs
  `TAILSCALE_API_KEY` from the sops env.
- `scripts/tailscale-setup.sh`: host side, run on the host as root. A service
  that matches `serve.json` is not touched. A changed one is cleared and set
  again, so it is down for a moment.
- `scripts/ssh-config.sh`: writes the homelab block of your `~/.ssh/config`.

## Adding a service

1. Add it to `serve.json` and to the `svc:` list in `policy.hujson`.
2. `scripts/tailscale-api.sh service <name>` defines it with the ports from
   `serve.json` and the tag `tag:homelab-svc`. The policy then approves the
   host on its own.
3. `scripts/tailscale-api.sh policy` sends the policy.
4. Pull the repo on the host, then run `scripts/tailscale-setup.sh` there.
5. Re-run `scripts/ssh-config.sh` on your machine.

Both API commands show the difference to the live state and ask before they
write. Keep the order, the definition has to exist before the host advertises.

If the console shows the service with 0 hosts, the host advertised it before
the definition existed. Run `tailscale serve drain svc:<name>` and then
`tailscale serve advertise svc:<name>` on the host.

The first HTTPS request to a new name can time out while Tailscale gets its
certificate. Retry after a few seconds.

Git on the knot uses the tailnet name with port 2222
(`ssh://git@knot.<tailnet>.ts.net:2222/...`). The generated `knot.internal`
block has one `HostKeyAlias` and offers only the homelab key, so through it
port 2222 clashes with port 22 on the host key.
