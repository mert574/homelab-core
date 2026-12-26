#!/usr/bin/env bash
# Set up the nightly backup (scripts/backup.sh) on the Proxmox host. Run there as
# root from /root/homelab-core. Safe to run again, it prints the next step.
#
#   scripts/backup-setup.sh            install everything, enable the timer when the repository opens
#   scripts/backup-setup.sh login      sign in to Google Drive (needs the ssh command below)
#   scripts/backup-setup.sh init       the same as no argument, but create the folder and the repository
#   scripts/backup-setup.sh folder ID  on a rebuilt host: use the folder with this id
#   scripts/backup-setup.sh restored   on a rebuilt host, after the restore: enable the timer
set -euo pipefail

REPO=/root/homelab-core
REMOTE=gdrive
FOLDER=homelab-backup
STATE_DIR=/var/lib/homelab-backup # also in backup.sh
RCLONE_CONF="${RCLONE_CONFIG:-/root/.config/rclone/rclone.conf}"
LOGIN="ssh -t -o ExitOnForwardFailure=yes -L 53682:127.0.0.1:53682 proxmox $REPO/scripts/backup-setup.sh login"

# The timer uses the default repository, so check that one.
unset BACKUP_REPOSITORY RESTIC_PASSWORD

die() { echo "backup-setup: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root on the Proxmox host"
case "${1:-}" in
  '' | login | init | restored) ;;
  folder) [ -n "${2:-}" ] || die "the id of the folder is missing" ;;
  *) die "unknown argument: $1" ;;
esac

missing=()
for tool in restic rclone jq; do
  command -v "$tool" > /dev/null || missing+=("$tool")
done
if [ "${#missing[@]}" -gt 0 ]; then
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "${missing[@]}"
fi

has_remote() { rclone --config "$RCLONE_CONF" listremotes 2> /dev/null | grep -qx "$REMOTE:"; }

if [ "${1:-}" = login ]; then
  if ! has_remote; then
    umask 077
    mkdir -p "$(dirname "$RCLONE_CONF")"
    printf '\n[%s]\ntype = drive\nscope = drive.file\n' "$REMOTE" >> "$RCLONE_CONF"
    chmod 600 "$RCLONE_CONF"
  fi
  echo "Open the 127.0.0.1 link below in the browser on your computer and sign in."
  # rclone prints the token on stdout when it is done.
  rclone --config "$RCLONE_CONF" config update "$REMOTE" config_is_local=true > /dev/null \
    || die "the login failed, run the same command again"
  echo "Signed in. Next, on the Proxmox host: $REPO/scripts/backup-setup.sh"
  exit
fi

cat > /etc/systemd/system/homelab-backup.service <<EOF
[Unit]
Description=Back up Vaultwarden and the knot to Google Drive
Wants=network-online.target
After=network-online.target
OnFailure=homelab-backup-failed.service

[Service]
Type=oneshot
# restic and rclone find their cache and config through it
Environment=HOME=/root
ExecStart=$REPO/scripts/backup.sh
TimeoutStartSec=2h
EOF

# At most 100 tries, about 8 hours. The limit ends before the next night, so a new
# failure can send again.
cat > /etc/systemd/system/homelab-backup-failed.service <<EOF
[Unit]
Description=Send a message that the nightly backup failed
StartLimitIntervalSec=20h
StartLimitBurst=100

[Service]
Type=oneshot
ExecStart=$REPO/scripts/backup.sh notify-failed
TimeoutStartSec=2min
Restart=on-failure
RestartSec=5min
EOF

cat > /etc/systemd/system/homelab-backup.timer <<EOF
[Unit]
Description=Back up Vaultwarden and the knot every night

[Timer]
OnCalendar=*-*-* 03:30:00
RandomizedDelaySec=10m
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload

next_step() {
  echo "timer: $(systemctl is-enabled homelab-backup.timer || true)"
  echo "NEXT STEP: $*"
  exit
}

# The remote points at the backup folder by its id, so the folder can be moved to
# any place in the Drive. With the scope drive.file rclone can't see a folder that
# it didn't make, so a path through one would not work.
folder_id() {
  rclone --config "$RCLONE_CONF" config dump | jq -r --arg remote "$REMOTE" '.[$remote].root_folder_id // empty'
}

set_folder() {
  # Also prints the token on stdout.
  rclone --config "$RCLONE_CONF" config update "$REMOTE" "root_folder_id=$1" config_refresh_token=false > /dev/null
}

find_folder() {
  rclone --config "$RCLONE_CONF" lsjson --dirs-only "$REMOTE:" \
    | jq -r --arg folder "$FOLDER" '[.[] | select(.Path == $folder) | .ID][0] // empty'
}

make_folder() {
  local id
  id="$(find_folder)" || die "can't list the Google Drive, so nothing was created"
  [ -z "$id" ] || die "there is a folder $FOLDER already. To use it run: $REPO/scripts/backup-setup.sh folder $id"
  rclone --config "$RCLONE_CONF" mkdir "$REMOTE:$FOLDER"
  id="$(find_folder)"
  [ -n "$id" ] || die "can't find the new folder $FOLDER"
  set_folder "$id"
}

has_remote || next_step "sign in to Google Drive. Run this on your computer:
  $LOGIN"

[ "${1:-}" != folder ] || set_folder "$2"
if [ -z "$(folder_id)" ]; then
  [ "${1:-}" = init ] || next_step "choose the folder.
For the first setup: $REPO/scripts/backup-setup.sh init
If you had backups before, open the folder $FOLDER on the Google Drive website. The id
is the last part of the address: $REPO/scripts/backup-setup.sh folder ID"
  make_folder
fi

restic_status=0
config="$("$REPO/scripts/backup.sh" restic cat config)" || restic_status=$?

# restic's exit code for a repository that does not exist
if [ "$restic_status" -eq 10 ]; then
  [ "${1:-}" = init ] || next_step "there is no repository yet. Create it with: $REPO/scripts/backup-setup.sh init
Not if you had backups before. Then this is another Google account or another client
id, which can't see the old folder. See the restore steps in DEPLOY.md first."
  # rclone can say "not found" for other problems too, so look at the folder itself.
  files="$(rclone --config "$RCLONE_CONF" lsf "$REMOTE:")" \
    || die "can't list the folder $FOLDER, so nothing was created"
  [ -z "$files" ] || die "the folder $FOLDER has files but no repository that opens, so nothing was created. Look at it first."
  "$REPO/scripts/backup.sh" restic init
  config="$("$REPO/scripts/backup.sh" restic cat config)"
elif [ "$restic_status" -ne 0 ]; then
  echo "backup-setup: the repository does not open, see the error above" >&2
  echo "timer: $(systemctl is-enabled homelab-backup.timer || true)" >&2
  echo "If the Google login is the problem, run this on your computer:" >&2
  echo "  $LOGIN" >&2
  exit 1
fi

# On a rebuilt host the services are empty. Nightly backups of that would push the
# good ones out.
own="$STATE_DIR/repository-$(jq -r .id <<< "$config")"
if [ "${1:-}" != restored ] && [ ! -e "$own" ]; then
  backups="$("$REPO/scripts/backup.sh" restic snapshots --json | jq length)"
  [ "$backups" -eq 0 ] || next_step "the repository has $backups backups and this host made none of them.
Restore them first (DEPLOY.md, Backups). Then turn the timer on with:
  $REPO/scripts/backup-setup.sh restored"
fi
install -d "$STATE_DIR"
touch "$own"

systemctl enable --now homelab-backup.timer
echo "done. next run: $(systemctl show -P NextElapseUSecRealtime homelab-backup.timer)"
echo "To back up now: systemctl start homelab-backup, then journalctl -u homelab-backup"
