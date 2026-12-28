#!/usr/bin/env bash
# hub-status reads the table of `regent ls` on stdin and prints
# "<epoch> <running> <needs>" for greeting.sh. It fails on a table without
# the expected headers.
#
# running counts the sessions that are working or starting. needs counts the
# ones that wait for a person: blocked, in error, or done with no parent. regent
# watch passes the answer of a done session with a parent to that parent.
#
# NAME and FOLDER can hold spaces, so the columns are cut at the places of the
# headers. tabwriter keeps them in line.

export LC_ALL=C.UTF-8 # tabwriter counts characters, so the offsets must too

read -r header || exit 1
offset() {
  local before=${header%%"$1"*}
  [ "$before" != "$header" ] && echo "${#before}"
}
state_at=$(offset " STATE ") && driver_at=$(offset " DRIVER ") &&
  parent_at=$(offset " PARENT ") && folder_at=$(offset " FOLDER ") || exit 1

running=0
needs=0
while IFS= read -r row; do
  read -r state <<<"${row:state_at:driver_at-state_at}"
  read -r parent <<<"${row:parent_at:folder_at-parent_at}"
  case ${state%\?} in
    working | starting) ((running += 1)) ;;
    blocked* | error) ((needs += 1)) ;;
    done) [ "$parent" = - ] && ((needs += 1)) ;;
  esac
done

echo "$(date +%s) $running $needs"
