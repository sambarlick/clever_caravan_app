#!/bin/sh
# Copyright (c) 2026 Samuel Myers. All rights reserved.
#
# Runs on the MP135, sent there by the App. Usage: bridge_install.sh <folder>
# <folder> holds payload/ (the bridge) and mqtt.json (broker login).
#
# The old version stays in place until the new one has proved it runs. The last
# line printed is RESULT=ok, RESULT=rolled_back or RESULT=failed.

IN=$1
BASE=/opt/clever_caravan_bridge
UNIT=clever-caravan-bridge.service
UNIT_FILE=/etc/systemd/system/$UNIT
SETTLE=15

exec 9> /run/clever-caravan-bridge-install.lock
flock -n 9 || { echo "Another install is running."; exit 1; }

version=$(cat "$IN/payload/VERSION") || exit 1
new="releases/$version-$(date +%s)"

mkdir -p "$BASE/releases" "$BASE/config" || exit 1
chmod 700 "$BASE/config"

# If an earlier install was cut off (power loss), "pending" names the last
# version known to work.
if [ -e "$BASE/pending" ]; then
  prev=$(cat "$BASE/pending")
else
  prev=$(readlink "$BASE/current" 2>/dev/null)
fi
[ -n "$prev" ] && [ ! -d "$BASE/$prev" ] && prev=""

point_at() {
  ln -sfn "$1" "$BASE/current.new" && mv -T "$BASE/current.new" "$BASE/current" \
    && cp "$BASE/$1/bridge.service" "$UNIT_FILE" \
    && systemctl daemon-reload && systemctl enable -q "$UNIT"
}

# Started, still running after a while, and did not restart by itself.
healthy() {
  systemctl reset-failed "$UNIT" 2>/dev/null
  systemctl restart "$UNIT" || return 1
  before=$(systemctl show -p NRestarts --value "$UNIT")
  sleep "$SETTLE"
  [ "$(systemctl is-active "$UNIT")" = "active" ] || return 1
  [ "$(systemctl show -p NRestarts --value "$UNIT")" = "$before" ]
}

cp -r "$IN/payload" "$BASE/$new" || { rm -rf "${BASE:?}/$new"; echo "Could not copy the files."; exit 1; }
chmod -R u+rwX,go-w "$BASE/$new"
[ -f "$BASE/config/mqtt.json" ] && cp -p "$BASE/config/mqtt.json" "$BASE/config/mqtt.json.old"
cp "$IN/mqtt.json" "$BASE/config/mqtt.json.new" && chmod 600 "$BASE/config/mqtt.json.new" \
  && mv "$BASE/config/mqtt.json.new" "$BASE/config/mqtt.json" || exit 1

printf '%s' "$prev" > "$BASE/pending" && sync

# Older bridges that cannot share the CAN port, listed by the new version.
# "replaced" remembers what was running, even if the power fails here.
if [ -f "$BASE/$new/replaces" ]; then
  while read -r unit; do
    [ -n "$unit" ] || continue
    if systemctl is-enabled -q "$unit" 2>/dev/null || systemctl is-active -q "$unit"; then
      grep -qxF "$unit" "$BASE/replaced" 2>/dev/null || echo "$unit" >> "$BASE/replaced"
      systemctl disable -q --now "$unit"
    fi
  done < "$BASE/$new/replaces"
fi

if point_at "$new" && healthy; then
  rm -f "$BASE/pending" "$BASE/replaced" "$BASE/config/mqtt.json.old"
  for dir in "$BASE"/releases/*; do
    case "$dir" in
      "$BASE/$new"|"$BASE/$prev") ;;
      *) rm -rf "$dir" ;;
    esac
  done
  sync
  echo "RESULT=ok"
  exit 0
fi

echo "--- last log lines from $version ---"
journalctl -u "$UNIT" -n 25 --no-pager -o cat 2>/dev/null
systemctl stop "$UNIT"

if [ -n "$prev" ]; then
  [ -f "$BASE/config/mqtt.json.old" ] && mv "$BASE/config/mqtt.json.old" "$BASE/config/mqtt.json"
  if point_at "$prev" && healthy; then
    result=rolled_back
  else
    result=failed
  fi
else
  # First install: leave nothing of ours running.
  systemctl disable -q "$UNIT"
  rm -f "$BASE/current" "$UNIT_FILE"
  systemctl daemon-reload
  result=failed
fi

# Put any older bridge back, unless ours is running again.
if [ "$result" = "failed" ] && [ -f "$BASE/replaced" ]; then
  systemctl stop "$UNIT" 2>/dev/null
  while read -r unit; do
    systemctl enable -q --now "$unit" && result=rolled_back
  done < "$BASE/replaced"
fi
rm -f "$BASE/replaced" "$BASE/pending"
rm -rf "${BASE:?}/$new"
sync
echo "RESULT=$result"
[ "$result" = "rolled_back" ]
