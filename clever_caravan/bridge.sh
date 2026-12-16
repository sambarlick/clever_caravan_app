# shellcheck shell=bash
# Copyright (c) 2026 Samuel Myers. All rights reserved.
#
# Installs and updates the Waymote bridge on the MP135 over SSH.
# Sourced by run.sh. The half that runs on the MP135 is bridge_install.sh.

BRIDGE_SRC=/bridges/waymote
BRIDGE_DATA=/data/bridge
BRIDGE_KEY="$BRIDGE_DATA/id_ed25519"
BRIDGE_KNOWN="$BRIDGE_DATA/known_hosts"
BRIDGE_FAILED="$BRIDGE_DATA/failed_version"
BRIDGE_REMOTE=/opt/clever_caravan_bridge
BRIDGE_LAST_MSG=""

# Log a message once, not on every check.
bridge_say() {
  local level=$1 msg=$2
  [ "$msg" = "$BRIDGE_LAST_MSG" ] && return 0
  BRIDGE_LAST_MSG=$msg
  "bashio::log.$level" "$msg"
}

bridge_option() {
  local value
  value=$(bashio::config "$1" 2>/dev/null) || value=""
  [ "$value" = "null" ] && value=""
  printf '%s' "$value"
}

bridge_prepare() {
  mkdir -p "$BRIDGE_DATA" && chmod 700 "$BRIDGE_DATA" || return 1
  # A version that failed is tried again when the App is restarted.
  rm -f "$BRIDGE_FAILED"
  if [ ! -s "$BRIDGE_KEY" ]; then
    rm -f "$BRIDGE_KEY" "$BRIDGE_KEY.pub"
    ssh-keygen -q -t ed25519 -N "" -C "clever-caravan-app" -f "$BRIDGE_KEY" || return 1
    bashio::log.info "Bridge: created this rig's SSH key."
  fi
}

bridge_ssh() {
  local host=$1
  shift
  ssh -i "$BRIDGE_KEY" -o IdentitiesOnly=yes -o BatchMode=yes \
    -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$BRIDGE_KNOWN" \
    -o ConnectTimeout=10 -o ServerAliveInterval=10 -o ServerAliveCountMax=3 \
    -o LogLevel=ERROR -- "root@$host" "$@"
}

bridge_show_key() {
  local key
  key=$(cat "$BRIDGE_KEY.pub")
  bridge_say warning "Bridge: the MP135 does not trust this App yet. Paste this one line on the MP135 as root, once:

mkdir -p /root/.ssh && chmod 700 /root/.ssh && echo '$key' >> /root/.ssh/authorized_keys && chmod 600 /root/.ssh/authorized_keys
"
}

# Explain a failed connection in plain words.
bridge_explain() {
  local host=$1 err=$2
  case "$err" in
    *"Permission denied"*)
      bridge_show_key ;;
    *"IDENTIFICATION HAS CHANGED"*|*"Host key verification failed"*)
      bridge_say error "Bridge: the device at $host is not the one this App first connected to. If you replaced or reflashed the MP135, turn Waymote bridge off, restart the App, then turn it on again." ;;
    *)
      bridge_say warning "Bridge: cannot reach the MP135 at $host. It will keep trying. (${err##*$'\n'})" ;;
  esac
}

# The broker login the bridge should use, as JSON.
bridge_mqtt_json() {
  local ha_ip=$1 host port user pass
  host=$(bridge_option bridge_mqtt_host)
  port=$(bridge_option bridge_mqtt_port)
  user=$(bridge_option bridge_mqtt_username)
  pass=$(bridge_option bridge_mqtt_password)
  # Blank address: the broker runs on this Home Assistant, whose address is
  # the one the MP135 sees this SSH session coming from.
  [ -n "$host" ] || host=$ha_ip
  if [ -z "$user" ] && bashio::services.available "mqtt" 2>/dev/null; then
    user=$(bashio::services "mqtt" "username" 2>/dev/null) || user=""
    pass=$(bashio::services "mqtt" "password" 2>/dev/null) || pass=""
  fi
  MQTT_PW=$pass jq -nS --arg host "$host" --arg port "${port:-1883}" --arg user "$user" \
    '{host: $host, port: ($port | tonumber), username: $user, password: env.MQTT_PW}'
}

sync_bridge() {
  if ! bashio::config.true 'waymote_bridge'; then
    rm -f "$BRIDGE_KNOWN"
    return 0
  fi

  local host want err probe
  host=$(bridge_option waymote_bridge_host)
  if [ -z "$host" ]; then
    bridge_say warning "Bridge: enter the MP135's address in the Configuration tab."
    return 0
  fi
  if ! [[ "$host" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]; then
    bridge_say error "Bridge: '$host' is not a valid address."
    return 0
  fi
  want=$(cat "$BRIDGE_SRC/VERSION") || return 1

  # --- what is on the MP135 now? ---
  err=$(mktemp)
  # shellcheck disable=SC2016  # expands on the MP135, not here
  if ! probe=$(bridge_ssh "$host" '
      b='"$BRIDGE_REMOTE"'
      echo "from=${SSH_CONNECTION%% *}"
      echo "version=$(cat $b/current/VERSION 2>/dev/null)"
      [ -e $b/pending ] && echo "pending=yes"
      echo "mqtt=$(sha256sum < $b/config/mqtt.json 2>/dev/null | cut -d" " -f1)"
      echo "active=$(systemctl is-active clever-caravan-bridge.service 2>/dev/null)"
      echo "python=$(python3 -c "import sys; print(int(sys.version_info >= (3, 9)))" 2>/dev/null)"
      ' < /dev/null 2> "$err"); then
    bridge_explain "$host" "$(cat "$err")"
    rm -f "$err"
    return 0
  fi
  rm -f "$err"

  local from have pending have_mqtt active python
  from=$(sed -n 's/^from=//p' <<< "$probe")
  have=$(sed -n 's/^version=//p' <<< "$probe")
  pending=$(sed -n 's/^pending=//p' <<< "$probe")
  have_mqtt=$(sed -n 's/^mqtt=//p' <<< "$probe")
  active=$(sed -n 's/^active=//p' <<< "$probe")
  python=$(sed -n 's/^python=//p' <<< "$probe")
  if [ "$python" != "1" ]; then
    bridge_say error "Bridge: the MP135 needs Python 3.9 or newer."
    return 0
  fi

  local work mqtt_sum
  work=$(mktemp -d)
  chmod 700 "$work"
  if ! bridge_mqtt_json "$from" > "$work/mqtt.json"; then
    rm -rf "$work"
    bridge_say error "Bridge: the MQTT settings are not valid."
    return 0
  fi
  mqtt_sum=$(sha256sum < "$work/mqtt.json" | cut -d' ' -f1)

  if [ "$have" = "$want" ] && [ -z "$pending" ]; then
    if [ "$have_mqtt" != "$mqtt_sum" ]; then
      if bridge_ssh "$host" "umask 077; cat > $BRIDGE_REMOTE/config/mqtt.json.new && mv $BRIDGE_REMOTE/config/mqtt.json.new $BRIDGE_REMOTE/config/mqtt.json && systemctl restart clever-caravan-bridge.service" \
          < "$work/mqtt.json" > /dev/null 2>&1; then
        bridge_say info "Bridge: MQTT settings updated on the MP135."
      else
        bridge_say warning "Bridge: MQTT settings were sent but the bridge did not restart cleanly."
      fi
    elif [ "$active" = "active" ]; then
      bridge_say info "Bridge: $have is running on the MP135."
    else
      bridge_say error "Bridge: $have is installed but not running (${active:-unknown})."
    fi
    rm -rf "$work"
    return 0
  fi

  if [ "$(cat "$BRIDGE_FAILED" 2>/dev/null)" = "$want" ]; then
    rm -rf "$work"
    return 0
  fi

  # First installs go straight on. Updates respect the update window.
  if [ -n "$have" ] && [ -z "$pending" ] && ! bashio::config.true 'restart_now' && ! in_window; then
    bridge_say info "Bridge: $want is ready. It will be installed in the $WINDOW_START window."
    rm -rf "$work"
    return 0
  fi

  # --- install ---
  local sum out
  bridge_say info "Bridge: installing $want on the MP135 (was ${have:-none})."
  mkdir -p "$work/send"
  cp -r "$BRIDGE_SRC" "$work/send/payload" \
    && cp "$work/mqtt.json" /bridge_install.sh "$work/send/" \
    && tar -C "$work/send" -czf "$work/send.tgz" . || { rm -rf "$work"; return 1; }
  sum=$(sha256sum < "$work/send.tgz" | cut -d' ' -f1)

  out=$(bridge_ssh "$host" "
      umask 077
      d=\$(mktemp -d /var/tmp/ccbridge.XXXXXX) || exit 1
      trap 'rm -rf \"\$d\"' EXIT
      trap '' HUP PIPE
      cat > \$d/send.tgz
      [ \"\$(sha256sum < \$d/send.tgz | cut -d' ' -f1)\" = $sum ] || { echo RESULT=damaged; exit 1; }
      tar -C \$d -xzf \$d/send.tgz && sh \$d/bridge_install.sh \$d
      " < "$work/send.tgz" 2>&1) || true
  rm -rf "$work"

  case "$(sed -n 's/^RESULT=//p' <<< "$out" | tail -1)" in
    ok)
      bridge_say info "Bridge: $want installed and running." ;;
    rolled_back)
      echo "$want" > "$BRIDGE_FAILED"
      bashio::log.error "Bridge: $want did not start properly. The MP135 is back on ${have:-its previous bridge}. Details:"
      echo "$out" ;;
    failed)
      echo "$want" > "$BRIDGE_FAILED"
      bashio::log.error "Bridge: $want did not start, and there was no working version to go back to. Details:"
      echo "$out" ;;
    *)
      # Connection lost or the copy was damaged: try again next time.
      bridge_say warning "Bridge: the install was interrupted. It will try again. (${out##*$'\n'})" ;;
  esac
}
