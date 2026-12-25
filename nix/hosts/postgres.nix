# Postgres as a NixOS service. Apps reach it over the LAN. Tuned light for 512MB.
# No app databases are declared right now; add them to ensureDatabases/ensureUsers.
{ config, pkgs, lib, ... }:
{
  imports = [ ../modules/base.nix ../modules/sops.nix ];
  networking.interfaces.eth0.ipv4.addresses = [{ address = "192.168.178.102"; prefixLength = 24; }];

  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_18; # latest major; bump with the channel
    enableTCPIP = true;           # listen beyond the unix socket so LAN apps can reach it

    settings = {
      password_encryption = "scram-sha-256";
      shared_buffers = "128MB";
      work_mem = "8MB";
      max_connections = 50;
    };

    # peer auth locally, password auth from the home LAN only
    authentication = lib.mkForce ''
      local all all peer
      host  all all 192.168.178.0/24 scram-sha-256
    '';
  };

  networking.firewall.allowedTCPPorts = [ 5432 ];
}
