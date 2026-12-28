#!/usr/bin/env bash
# hub-status counts the regent sessions for greeting.sh.
#
# Usage: regent ls | hub-status
#
# It prints one line "<epoch> <running> <needs>" and fails when the table
# lacks the expected headers.
#
#   running  Sessions that are working or starting.
#   needs    Sessions that wait for the user. These are the blocked ones, the
#            ones in error and the done ones the user drives. regent watch
#            passes the answers of other done sessions on. A main session is
#            done after every reply, so it never counts.
#
# NAME and FOLDER can hold spaces, so each column is cut at the place of its
# header. regent aligns the table, so the places hold for every row.

export LC_ALL=C.UTF-8 # tabwriter counts characters, so the offsets must too

read -r header
# offset prints the place of $1 in the header and fails when it is missing.
offset() {
  local before=${header%%"$1"*}
  [ "$before" != "$header" ] && echo "${#before}"
}
kind_at=$(offset " KIND ") && state_at=$(offset " STATE ") &&
  driver_at=$(offset " DRIVER ") && parent_at=$(offset " PARENT ") || exit 1

running=0
needs=0
while IFS= read -r row; do
  read -r kind <<<"${row:kind_at:state_at-kind_at}"
  read -r state <<<"${row:state_at:driver_at-state_at}"
  read -r driver <<<"${row:driver_at:parent_at-driver_at}"
  case ${state%\?} in
    working | starting) ((running += 1)) ;;
    blocked* | error) ((needs += 1)) ;;
    done) [ "$driver" = user ] && [ "$kind" != main ] && ((needs += 1)) ;;
  esac
done

echo "$(date +%s) $running $needs"
