#!/bin/sh

set -eu

SYNCTHING_HOME=/var/syncthing

mkdir -p "$SYNC_FOLDER_PATH"
printf '%s' "$STGUI_PASSWORD" \
  | syncthing generate --home="$SYNCTHING_HOME" --gui-user="$STGUI_USER" --gui-password=-
unset STGUI_PASSWORD
unset STGUIADDRESS STGUIAPIKEY

# The v2 CLI does not expose natEnabled as a config command; set it in config.xml before startup.
sed -i 's#<natEnabled>true</natEnabled>#<natEnabled>false</natEnabled>#' "$SYNCTHING_HOME/config.xml"
# The NAS SMB mount rounds file modification times to whole seconds.
sed -i 's#<modTimeWindowS>0</modTimeWindowS>#<modTimeWindowS>1</modTimeWindowS>#g' "$SYNCTHING_HOME/config.xml"

syncthing serve --home="$SYNCTHING_HOME" --gui-address=0.0.0.0:8384 --no-browser --no-upgrade &
syncthing_pid=$!
trap 'kill "$syncthing_pid" 2>/dev/null || true; wait "$syncthing_pid"' INT TERM

until syncthing cli --home="$SYNCTHING_HOME" show system >/dev/null 2>&1; do
  if ! kill -0 "$syncthing_pid" 2>/dev/null; then
    wait "$syncthing_pid"
    exit 1
  fi
  sleep 1
done

local_device_id="$(syncthing device-id --home="$SYNCTHING_HOME")"
syncthing cli --home="$SYNCTHING_HOME" config devices "$local_device_id" name set "$SYNCTHING_DEVICE_NAME"

if ! syncthing cli --home="$SYNCTHING_HOME" config folders list | grep -Fq "$SYNC_FOLDER_ID"; then
  syncthing cli --home="$SYNCTHING_HOME" config folders add \
    --id "$SYNC_FOLDER_ID" --label "$SYNC_FOLDER_LABEL" --path "$SYNC_FOLDER_PATH"
fi
syncthing cli --home="$SYNCTHING_HOME" config folders "$SYNC_FOLDER_ID" type set "$SYNC_FOLDER_TYPE"
syncthing cli --home="$SYNCTHING_HOME" config folders "$SYNC_FOLDER_ID" ignore-perms set true
syncthing cli --home="$SYNCTHING_HOME" config options global-ann-enabled set false
syncthing cli --home="$SYNCTHING_HOME" config options relays-enabled set false
# Local discovery in the pod network advertises unreachable pod addresses; clients use the stable sync service address.
syncthing cli --home="$SYNCTHING_HOME" config options local-ann-enabled set false

while IFS=' ' read -r device_id device_name; do
  [ -n "$device_id" ] || continue
  devices="$(syncthing cli --home="$SYNCTHING_HOME" config devices list)"
  if ! printf '%s' "$devices" | grep -Fq "$device_id"; then
    syncthing cli --home="$SYNCTHING_HOME" config devices add \
      --device-id "$device_id" --name "$device_name"
  fi

  folder_devices="$(syncthing cli --home="$SYNCTHING_HOME" config folders "$SYNC_FOLDER_ID" devices list)"
  if ! printf '%s' "$folder_devices" | grep -Fq "$device_id"; then
    syncthing cli --home="$SYNCTHING_HOME" config folders "$SYNC_FOLDER_ID" devices add \
      --device-id "$device_id"
  fi
done < /bootstrap/devices.tsv

wait "$syncthing_pid"
