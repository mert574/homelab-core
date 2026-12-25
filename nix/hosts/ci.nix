# CI runner box. GitHub Actions runners for now, one per repo, since a personal
# account can't share a runner between repos. Jobs run on the host (no Docker)
# and reach Garage over the LAN. When the repos move to Tangled, a spindle
# (services.tangled.spindle) replaces these runners here.
{ config, pkgs, unstable, ... }:
let
  runner = repo: label: {
    enable = true;
    # GitHub stops talking to old runner versions, and stable falls behind
    package = unstable.github-runner;
    url = "https://github.com/mert574/${repo}";
    name = "ci-${repo}";
    # not under /run/github-runner, which the runners use for their own dirs
    tokenFile = "/run/github-runner-token/token";
    replace = true;
    extraLabels = [ label ];
    extraPackages = with pkgs; [ nix git gnutar xz gzip curl unzip awscli2 ];
  };
in
{
  imports = [ ../modules/base.nix ../modules/sops.nix ];
  networking.interfaces.eth0.ipv4.addresses = [{ address = "192.168.178.107"; prefixLength = 24; }];

  sops.secrets."homelab-env" = { };

  # actions like setup-node download prebuilt binaries that expect a normal Linux layout
  programs.nix-ld.enable = true;

  services.github-runners = {
    homelab-core = runner "homelab-core" "homelab-core";
    blog = runner "blog" "homelab-blog";
  };

  # The runners take a PAT (GITHUB_RUNNER_TOKEN) and register themselves. Same
  # extract pattern as vaultwarden-secrets.
  systemd.services.github-runner-token = {
    description = "extract GITHUB_RUNNER_TOKEN from the sops env";
    before = [ "github-runner-homelab-core.service" "github-runner-blog.service" ];
    requiredBy = [ "github-runner-homelab-core.service" "github-runner-blog.service" ];
    path = [ pkgs.coreutils pkgs.gnugrep ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      envfile=${config.sops.secrets."homelab-env".path}
      install -d -m 0700 /run/github-runner-token
      umask 077
      line="$(grep -m1 '^GITHUB_RUNNER_TOKEN=' "$envfile")" \
        || { echo "github-runner-token: GITHUB_RUNNER_TOKEN not found in env" >&2; exit 1; }
      val="''${line#GITHUB_RUNNER_TOKEN=}"
      val="''${val%\"}"; val="''${val#\"}"
      printf '%s' "$val" > /run/github-runner-token/token.tmp
      mv /run/github-runner-token/token.tmp /run/github-runner-token/token
    '';
  };
}
