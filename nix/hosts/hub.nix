# Hub: starts and steers AI coding sessions on my machines through Rex.
# Everything runs as `hub`, which has no sudo, so a session can't become root here.
#
# Joined to the tailnet by hand once, as root in the CT:
#   tailscale up --hostname=hub --advertise-tags=tag:homelab
{ config, pkgs, unstable, lib, ... }:
let
  rexPort = 7297;

  # a regent command that keeps running
  regentService = description: command: {
    inherit description;
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" "rex.service" ];
    after = [ "network-online.target" "rex.service" ];
    path = [ "/run/current-system/sw" "/home/hub/.local" ]; # rex and tailscale
    environment = {
      REX_RUNTIME_DIR = "/run/rex";
      REX_AUTOSTART = "0"; # a call during a rex restart must not start a second server
    };
    serviceConfig = {
      User = "hub";
      ExecStart = "/home/hub/.local/bin/regent ${command}";
      Restart = "always";
      RestartSec = "5s";
    };
  };
in
{
  imports = [ ../modules/base.nix ];
  networking.hostName = "hub";
  networking.interfaces.eth0.ipv4.addresses = [{ address = "192.168.178.108"; prefixLength = 24; }];

  users.groups.hub = { };
  users.users.hub = {
    isNormalUser = true;
    group = "hub";
    openssh.authorizedKeys.keys = config.users.users.mert.openssh.authorizedKeys.keys;
  };

  environment.systemPackages = [
    unstable.go # stable nixpkgs stays on an older Go
    pkgs.sqlite
  ];

  services.tailscale = {
    enable = true;
    package = unstable.tailscale; # stable nixpkgs is behind on security fixes
  };
  # tailscaled hands the tailnet names to resolved. With the static resolv.conf
  # from base.nix they would never resolve.
  services.resolved.enable = true;
  networking.useHostResolvConf = lib.mkForce false;
  environment.etc."resolv.conf" = lib.mkForce { source = "/run/systemd/resolve/stub-resolv.conf"; };

  # Listens on the tailnet address because Tailscale Serve can't identify tagged
  # callers. A tagged node has no owner, so identified callers must be let in.
  services.rex = {
    enable = true;
    user = "hub";
    group = "hub";
    extraListen = [ "tailnet://:${toString rexPort}" ];
    tailnetAllowIdentified = true;
  };
  # tailscaled counts as started before the tailnet address exists
  systemd.services.rex.serviceConfig.ExecStartPre = "${lib.getExe config.services.tailscale.package} wait";
  networking.firewall.interfaces.tailscale0.allowedTCPPorts = [ rexPort ];
  # Rex won't start unless it can bind the IPv6 tailnet address too. The LAN side
  # stays IPv4-only, see base.nix.
  networking.enableIPv6 = lib.mkForce true;
  boot.kernel.sysctl."net.ipv6.conf.eth0.disable_ipv6" = true;
  # so a plain `rex` in a shell talks to the service and never starts its own server
  environment.sessionVariables = {
    REX_RUNTIME_DIR = "/run/rex";
    REX_AUTOSTART = "0";
  };

  # A program starts these sessions, so they should rarely wait for a person. Not
  # CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC, because it also stops updates.
  # Both have a mode so they are real files, claude warns about links out of /etc.
  environment.etc."claude-code/managed-settings.json" = {
    mode = "0444";
    source = (pkgs.formats.json { }).generate "claude-managed-settings.json" {
      env = {
        DISABLE_TELEMETRY = "1";
        DISABLE_ERROR_REPORTING = "1";
        DISABLE_FEEDBACK_COMMAND = "1";
        CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY = "1";
      };
      permissions.defaultMode = "auto";
      permissions.deny = [ "AskUserQuestion" ];
      spinnerTipsEnabled = false;
      theme = "dark";
    };
  };
  environment.etc."codex/config.toml" = {
    mode = "0444";
    source = (pkgs.formats.toml { }).generate "codex-config.toml" {
      # No sandbox. It blocked regent, which needs the network and its own data
      # folder, and it would block other tools the same way. Codex only asks when
      # a command needs more than the sandbox allows, so it now asks for nothing.
      approval_policy = "on-request";
      approvals_reviewer = "user";
      sandbox_mode = "danger-full-access";
      analytics.enabled = false;
      feedback.enabled = false;
      notice.hide_rate_limit_model_nudge = true;
      tui.show_tooltips = false;
      tui.resume_cwd = "session"; # otherwise it asks which folder to resume in
    };
  };

  # The official claude and codex builds update faster than nixpkgs. They expect a
  # normal Linux layout, hence nix-ld.
  programs.nix-ld.enable = true;
  environment.localBinInPath = true;
  systemd.services.ai-clis = {
    description = "install or update claude and codex for the hub user";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    startAt = "daily";
    path = with pkgs; [ bash curl gawk gnugrep gnused gnutar gzip jq ];
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
    };
    script = ''
      set -o pipefail
      export PATH="$HOME/.local/bin:$PATH"
      if [ -x "$HOME/.local/bin/claude" ]; then
        claude update
      else
        curl -fsSL https://claude.ai/install.sh | bash
      fi
      curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh
    '';
  };

  # This tick starts the scheduled jobs that are due and starts the orchestrator
  # chat again when it is gone. The binary is built by hand into the home of `hub`.
  systemd.services.regent-tick = {
    description = "start the regent jobs that are due and the orchestrator chat";
    after = [ "rex.service" ];
    path = [ "/run/current-system/sw" "/home/hub/.local" ]; # rex, and the CLIs a job starts
    # without it rex starts a server of its own and the jobs miss the sessions here
    environment.REX_RUNTIME_DIR = "/run/rex";
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
      ExecStart = [
        "/home/hub/.local/bin/regent job tick"
        "/home/hub/.local/bin/regent orchestrator"
      ];
    };
  };
  systemd.timers.regent-tick = {
    description = "run regent job tick every minute";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:*:00";
      AccuracySec = "1s"; # the default lets a tick fire up to a minute late
    };
  };

  # Writes the session counts for the terminal greeting (greeting/). The Macs
  # copy the file over ssh, so it goes where every user can read it.
  systemd.services.hub-status = {
    description = "write the counts of the regent sessions for the greeting";
    after = [ "rex.service" ];
    path = [ "/run/current-system/sw" "/home/hub/.local" ];
    environment = {
      REX_RUNTIME_DIR = "/run/rex";
      REX_AUTOSTART = "0";
    };
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
      TimeoutSec = "50s";
      RuntimeDirectory = "hub-status";
      RuntimeDirectoryMode = "0755";
      RuntimeDirectoryPreserve = "yes"; # the greeting reads it between runs
    };
    script = ''
      set -o pipefail
      d=/run/hub-status
      regent ls | ${pkgs.writeShellScript "hub-status" (builtins.readFile ../../greeting/hub-status.sh)} >"$d/status.tmp"
      mv "$d/status.tmp" "$d/status"
    '';
  };
  systemd.timers.hub-status = {
    description = "write the counts of the regent sessions every minute";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*:*:00";
      AccuracySec = "1s";
    };
  };
  # the same greeting as on the Macs, in every interactive shell here
  programs.bash.interactiveShellInit = ''
    HUB_STATUS=/run/hub-status/status ${pkgs.writeShellScript "greeting" (builtins.readFile ../../greeting/greeting.sh)}
  '';

  # Telegram gives the messages of a bot to one reader only, so run no second
  # bridge with the same telegram.toml.
  systemd.services.regent-bridge = regentService "answer Telegram messages about the regent sessions" "bridge";
  # It also starts waiting jobs, but only regent-tick sees that a job is due.
  systemd.services.regent-watch = regentService "pass the answers of regent sessions to their parents" "watch";

  # The Proxmox host writes the file after each backup (scripts/backup.sh), with
  # the unix time of the newest backup of each service. This CT can't open the
  # backups itself, because its sessions run without a sandbox.
  systemd.services.backup-age = {
    description = "send a message when the newest backup is too old";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    path = [ pkgs.gawk "/home/hub/.local" ];
    environment.NEWEST = "/var/lib/homelab-backup/newest";
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
    };
    script = ''
      services="vaultwarden knot" # the same as SERVICES in scripts/backup.sh
      max_hours=36
      now=$(date +%s)
      problems=""
      for service in $services; do
        time=$(awk -v s="$service" '$1 == s { print $2 }' "$NEWEST" || true)
        if [[ ! "$time" =~ ^[1-9][0-9]{0,11}$ ]] || (( time > now + 3600 )); then
          problems+=" $service: age unknown."
        elif (( now - time > max_hours * 3600 )); then
          problems+=" $service: $(( (now - time) / 3600 )) hours old."
        fi
      done
      others=$(awk -v s=" $services " 'NF && !index(s, " " $1 " ")' "$NEWEST" || true)
      if [ -n "$others" ]; then
        problems+=" The file has a service this check does not know."
      fi
      if [ -z "$problems" ]; then
        echo "all backups are newer than $max_hours hours"
        exit 0
      fi
      echo "$problems"
      regent notify "The newest backup is too old or unknown.$problems See \`journalctl -u homelab-backup\` on Proxmox."
    '';
  };
  systemd.timers.backup-age = {
    description = "check the age of the backups every day";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "*-*-* 11:00:00";
      Persistent = true;
    };
  };

  # The notes of the AI sessions are a git clone in the home of `hub`, set up by
  # hand. The script that syncs it lives in the clone.
  systemd.services.notes-sync = {
    description = "sync the notes clone with its remote";
    path = with pkgs; [ bash git openssh coreutils findutils gnugrep ];
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
      ExecStart = "${pkgs.bash}/bin/bash /home/hub/.claude/knowledge/_sync/notes-sync";
    };
  };
  systemd.timers.notes-sync = {
    description = "sync the notes clone every 10 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "10min";
    };
  };
  systemd.services.notes-bundle = {
    description = "keep a git bundle of the notes clone";
    path = with pkgs; [ git coreutils findutils ];
    serviceConfig = {
      Type = "oneshot";
      User = "hub";
    };
    script = ''
      d=/home/hub/notes-bundles
      mkdir -p "$d"
      git -C /home/hub/.claude/knowledge bundle create "$d/notes-$(date +%F).bundle" --all
      ls -1t "$d"/*.bundle | tail -n +8 | xargs -r rm --
    '';
  };
  systemd.timers.notes-bundle = {
    description = "bundle the notes clone daily, the last 7 are kept";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
  };
}
