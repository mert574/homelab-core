# Tangled knot: the git server behind repos on https://tangled.org. The web app
# stays theirs, the repos live here. HTTP on :5555, git over SSH on :2222. State
# is in /var/lib/knot and survives nixos-rebuild.
#
# Not public. It is on the LAN, and the Proxmox host serves it on the tailnet as
# the Tailscale Service `knot` (HTTPS on 443, git over SSH on 2222). The container
# is no tailnet node. Before it goes public, `contact.email` needs a real address
# and `atproto.crawlers` has to go. Behind the Cloudflare tunnel it also needs
# `xrpc.trusted_proxies` and `xrpc.trusted_proxy_header`, and SSH on :2222 needs its own way in.
{ config, pkgs, ... }:
let
  cfg = config.services.tangled.knot-rs;
  keyDir = "/var/lib/knot-key";
in
{
  imports = [ ../modules/base.nix ];
  networking.hostName = "knot";
  networking.interfaces.eth0.ipv4.addresses = [{ address = "192.168.178.110"; prefixLength = 24; }];

  services.tangled.knot-rs = {
    enable = true;
    environmentFile = "${keyDir}/env"; # KNOT_MASTER_KEY, from knot-master-key below
    settings = {
      server = {
        # Also the knot's identity (did:web:<hostname>), so changing it later
        # means starting over with an empty /var/lib/knot.
        hostname = "knot.mert574.dev";
        admins = [ "did:plc:im4vptbzltngpeqq2wz5nv3q" ]; # mert.tngl.sh
        # IPv6 is off in base.nix, and both default to an IPv6 or loopback address
        listen_addr = "0.0.0.0:5555";
        ssh_listen_addr = "0.0.0.0:2222";
      };
      # The default sha256 repos can't exchange commits with GitHub.
      git.object_format = "sha1";
      atproto.plc_directory = "https://plc.directory";
      # By default every start announces the hostname to public relays.
      atproto.crawlers = [ ];
      # By default tangled.org's mirror may read private repos.
      sync.indexers = [ ];
      # By default every start asks a tangled.org knot for records of older knots.
      social.foster_url = "";
      contact.email = "nobody@nobody.invalid";
    };
  };

  # The master key is made here once and never leaves the box on its own. Without
  # it the sealed keys can't be read, so never make a second one next to them.
  systemd.services.knot-master-key = {
    description = "make the knot's master key on first start";
    before = [ "knot-rs.service" ];
    requiredBy = [ "knot-rs.service" ];
    path = [ pkgs.coreutils pkgs.openssl ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      [ -s ${keyDir}/env ] && exit 0
      if [ -e ${cfg.settings.secrets.sealed_key_file} ]; then
        echo "${keyDir}/env is gone but the sealed keys exist, restore it from the backup" >&2
        exit 1
      fi
      umask 077
      install -d -m 0700 ${keyDir}
      printf 'KNOT_MASTER_KEY=%s\n' "$(openssl rand -base64 32)" > ${keyDir}/env.tmp
      mv ${keyDir}/env.tmp ${keyDir}/env
    '';
  };
}
