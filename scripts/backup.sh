#!/usr/bin/env bash
# Back up Vaultwarden and the knot with restic, encrypted, to Google Drive. Run
# on the Proxmox host as root. homelab-backup.timer runs it every night
# (scripts/backup-setup.sh installs it).
#
#   scripts/backup.sh                    back up, remove old backups, check
#   scripts/backup.sh restic <args...>   run restic on the same repository
#   scripts/backup.sh notify-failed      send a message that the last run failed
#
# The files are read from a temporary LVM snapshot of the CT's disk. A snapshot
# is atomic, so SQLite and the git repos are consistent and nothing has to stop.
set -euo pipefail

# The root of the remote is the backup folder, set by its id in backup-setup.sh.
REPOSITORY="${BACKUP_REPOSITORY:-rclone:gdrive:}"
KEEP=(--keep-daily 7 --keep-weekly 4)
# The backup-age check in nix/hosts/hub.nix has the same names. It sends a
# message when the two lists differ.
SERVICES=(vaultwarden knot)
declare -A CT=([vaultwarden]=112 [knot]=110)
declare -A PATHS=(
  [vaultwarden]="/var/lib/vaultwarden"
  [knot]="/var/lib/knot /var/lib/knot-key"
)
# A backup without this file is worth nothing, so it fails.
declare -A NEEDED=(
  [vaultwarden]=/var/lib/vaultwarden/db.sqlite3
  [knot]=/var/lib/knot-key/env
)

VG=pve
SNAPSHOT_PREFIX=homelab-backup-tmp-
SNAPSHOT_TAG=homelab-backup
RUN_DIR=/run/homelab-backup
STATE_DIR=/var/lib/homelab-backup # also in backup-setup.sh
HUB_CT=108
HUB_BIN=/run/current-system/sw/bin
HUB_FILE=/var/lib/homelab-backup/newest
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="$(hostname)"

export SOPS_AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-/root/.config/sops/age/keys.txt}"
export LVM_SUPPRESS_FD_WARNINGS=1

die() { echo "backup: $*" >&2; exit 1; }

notify_failed() {
  local service text="The nightly backup failed."
  local -a open=()
  for service in "${SERVICES[@]}"; do
    [ ! -e "$RUN_DIR/not-done/$service" ] || open+=("$service")
  done
  if [ -e "$RUN_DIR/not-done/repository" ]; then
    text+=" The repository on Google Drive could not be opened, so nothing was backed up. Check the Google login or the rclone client id."
  elif [ "${#open[@]}" -gt 0 ]; then
    local names="${open[*]}"
    text+=" Not backed up: ${names// /, }."
  elif [ -d "$RUN_DIR/not-done" ]; then
    text+=" The new backups were made, a step after them failed."
  fi
  text+=" See \`journalctl -u homelab-backup\` on Proxmox."
  pct exec "$HUB_CT" -- "$HUB_BIN/runuser" -u hub -- \
    "$HUB_BIN/env" HOME=/home/hub "PATH=$HUB_BIN" /home/hub/.local/bin/regent notify "$text"
}

[ "$(id -u)" -eq 0 ] || die "run as root"

case "${1:-}" in
  '' | restic) ;;
  notify-failed) notify_failed; exit ;;
  *) die "unknown argument: $1" ;;
esac

read_password() {
  # A test repository can bring its own password in RESTIC_PASSWORD.
  password="${RESTIC_PASSWORD:-}"
  unset RESTIC_PASSWORD
  if [ -z "$password" ]; then
    password="$(sops -d --extract '["RESTIC_PASSWORD"]' "$ROOT/secrets/homelab.enc.env")" \
      || die "can't read RESTIC_PASSWORD from the sops file"
    password="${password#\"}"
    password="${password%\"}"
  fi
  [ -n "$password" ] || die "RESTIC_PASSWORD is empty"
}

run_restic() {
  RESTIC_PASSWORD="$password" command restic --repo "$REPOSITORY" --retry-lock 10m "$@"
}

if [ "${1:-}" = restic ]; then
  shift
  read_password
  run_restic "$@"
  exit
fi

# These functions run behind `||`, where `set -e` is off, so each step returns
# on its own.

# Only removes a volume that has our name and our tag. Its origin has to be a disk
# of the same CT or be gone.
release() {
  local service="$1" snapshot="$SNAPSHOT_PREFIX$1" line name origin tags
  if mountpoint -q "$RUN_DIR/$service"; then
    umount "$RUN_DIR/$service" || return 1
  fi
  line="$(lvs --noheadings --separator '|' -o lv_name,origin,lv_tags -S "lv_name=$snapshot" "$VG" | tr -d ' ')" || return 1
  [ -n "$line" ] || return 0
  IFS='|' read -r name origin tags <<< "$line"
  if [ "$name" != "$snapshot" ] || [ "$tags" != "$SNAPSHOT_TAG" ] \
    || [[ -n "$origin" && "$origin" != vm-"${CT[$service]}"-disk-* ]]; then
    echo "$VG/$snapshot was not made by this script (origin '$origin', tags '$tags'), not removing it" >&2
    return 1
  fi
  lvremove -qq -y "$VG/$snapshot"
}

back_up() {
  local service="$1" snapshot="$SNAPSHOT_PREFIX$1" mnt="$RUN_DIR/$1" volume path output id status=0
  local -a paths
  read -ra paths <<< "${PATHS[$service]}"

  volume="$(pct config "${CT[$service]}" | awk -F'[:, ]+' '$1 == "rootfs" { print $3 }')" || return 1
  [ -n "$volume" ] || { echo "CT ${CT[$service]} has no rootfs volume" >&2; return 1; }

  release "$service" || return 1
  lvcreate -qq -s --addtag "$SNAPSHOT_TAG" -n "$snapshot" "$VG/$volume" || return 1
  lvchange -ay -K "$VG/$snapshot" || return 1
  mkdir -p "$mnt" || return 1
  mount -o ro,nosuid,nodev,noexec "/dev/$VG/$snapshot" "$mnt" || return 1

  for path in "${paths[@]}" "${NEEDED[$service]}"; do
    if [ -z "$(find "$mnt$path" -maxdepth 0 ! -empty 2> /dev/null)" ]; then
      echo "$path is missing or empty in CT ${CT[$service]}" >&2
      return 1
    fi
  done

  # restic also saves a backup when it could not read every file. So each one
  # starts as `incomplete` and gets the name of the service when it is whole.
  output="$(run_restic backup --host "$HOST" --tag incomplete "${paths[@]/#/$mnt}")" || status=$?
  echo "$output"
  [ "$status" -eq 0 ] || return 1
  id="$(awk '$1 == "snapshot" && $3 == "saved" { print $2 }' <<< "$output")"
  [ -n "$id" ] || return 1
  run_restic tag --set "$service" "$id" || return 1
  release "$service"
}

# Prints "<service> <unix time of its newest backup>". The time is "none" when
# there is no backup.
newest_backups() {
  local snapshots service newest
  snapshots="$(run_restic snapshots --host "$HOST" --json)" || return 1
  for service in "${SERVICES[@]}"; do
    newest="$(jq -r --arg s "$service" '.[]? | select(.tags == [$s]) | .time' <<< "$snapshots" \
      | date -f - +%s | sort -n | tail -n 1)" || return 1
    echo "$service ${newest:-none}"
  done
}

# The hub checks the age. It only gets these times, never the password or the
# Google token.
tell_hub() {
  local newest
  newest="$(newest_backups)" || return 1
  # shellcheck disable=SC2016 # expands in the CT
  timeout 60 pct exec "$HUB_CT" -- "$HUB_BIN/env" "PATH=$HUB_BIN" bash -c '
    set -e
    umask 022
    mkdir -p "$(dirname "$1")"
    printf "%s\n" "$2" > "$1.new"
    mv "$1.new" "$1"' _ "$HUB_FILE" "$newest"
}

# restic keeps the lock open too, so a run whose script was killed still counts
# as running until its restic is gone.
install -d -m 700 "$RUN_DIR"
exec 9> "$RUN_DIR/lock"
flock -n 9 || die "another backup is running"

clean_up() {
  local status=$? service
  trap '' INT TERM HUP
  for service in "${SERVICES[@]}"; do
    release "$service" || { echo "backup: can't clean up the snapshot of $service" >&2; status=1; }
  done
  exit "$status"
}
trap clean_up EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# notify-failed reads what is left in here.
install -d "$RUN_DIR/not-done"
rm -f "$RUN_DIR/not-done/repository"
touch "${SERVICES[@]/#/$RUN_DIR/not-done/}"

read_password

for service in "${SERVICES[@]}"; do
  release "$service" || true
done

# Only removes locks of dead runs. It also stops here when the repository
# doesn't open.
touch "$RUN_DIR/not-done/repository"
run_restic unlock || die "can't open the repository $REPOSITORY"
rm "$RUN_DIR/not-done/repository"

failed=0
for service in "${SERVICES[@]}"; do
  echo "== $service"
  if back_up "$service"; then
    rm "$RUN_DIR/not-done/$service"
  else
    echo "backup: $service FAILED" >&2
    failed=1
  fi
done

echo "== old backups"
# Keeps the newest incomplete one of each service, it can still be of use.
run_restic forget --host "$HOST" --tag incomplete --group-by paths --keep-last 1 || failed=1
if [ "$failed" -ne 0 ]; then
  echo "backup: a backup failed, so no old backups are removed" >&2
else
  tags=()
  for service in "${SERVICES[@]}"; do tags+=(--tag "$service"); done
  run_restic forget --host "$HOST" "${tags[@]}" --group-by host,tags "${KEEP[@]}" --prune || failed=1
fi

echo "== check"
# Reads every file back. That is a few MB, change it when the backups get big.
run_restic check --read-data || failed=1

# A test repository says nothing about the real backups.
if [ -z "${BACKUP_REPOSITORY:-}" ]; then
  tell_hub || echo "backup: can't write the times of the newest backups to the hub" >&2
fi

[ "$failed" -eq 0 ] || die "finished with errors"

# backup-setup.sh looks for this to tell a rebuilt host from this one.
repository_id="$(run_restic cat config | jq -r .id)"
install -d "$STATE_DIR"
touch "$STATE_DIR/repository-$repository_id"
echo "backup: done"
