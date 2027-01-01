# Home Assistant fresh install

Use this checklist for an empty HA volume. If you restored the HA volume, check
**Settings → Devices & services** first and skip anything already configured.

## Install and sign in

1. For a cluster rebuild, run `./k0s-cluster/install.sh` from the repo root.
   For HA alone, run `./k0s-cluster/install.sh home-assistant`.
2. Finish [Home Assistant](https://ha.home.justinricheson.com/) onboarding
   with KeePass `user-01`. Keep local login available. Rerun the HA installer
   if prompted.
3. Confirm `user-01` belongs to the `home-assistant` group in
   [Authelia](../authelia/files/users.json) and matches the local username.
   Select **Login with Authelia** in a private window to link the accounts.
4. Select [Home](https://ha.home.justinricheson.com/homelab-home/) as your
   default dashboard. Verify the [time zone and location](files/core.yaml)
   for sunset and the Home zone for phone presence. Add **Meteorologisk
   institutt (Met.no)** for weather if needed.

Manage the Home dashboard and automations in Git. Use the UI for the
connections below.

## Connect MQTT and restore the bedroom controls

1. In **Settings → Devices & services → Add integration → MQTT**, choose
   manual broker setup if prompted. Use `mosquitto.mosquitto.svc.cluster.local`,
   port `1883`, TCP, MQTT 5, keepalive 60 seconds, TLS off. Leave username
   and password blank. The [internal listener](../mosquitto/templates/configmap.yaml)
   allows anonymous connections.
2. Restore Zigbee2MQTT's device database and coordinator if needed. Otherwise
   pair the devices and give them the friendly names below. Enable
   [Home Assistant discovery](https://www.zigbee2mqtt.io/guide/usage/integrations/home_assistant.html)
    in Zigbee2MQTT.
3. Create **Master Bedroom** in **Settings → Areas, labels & zones**. Under
   **Settings → Devices & services → MQTT → Devices**, assign the three devices
   to that area. Open each switch entity's settings and set its display name.
   Check the entity IDs separately. The dashboard and automations use them directly.

| Zigbee2MQTT name | Entity ID or MQTT action topic | Display name or payload |
| --- | --- | --- |
| `plug-master-1` | `switch.plug_master_1` | Lamp |
| `plug-master-2` | `switch.plug_master_2` | Camera |
| `remote-master-1` | `zigbee2mqtt/remote-master-1/action` | `1_single` |

## Connect Frigate and the iPhone

1. Confirm Frigate uses the same MQTT broker. In **Settings → Devices & services
   → Add integration → Frigate**, use [Frigate's internal endpoint](https://docs.frigate.video/integrations/home-assistant/)
   `http://frigate.frigate.svc.cluster.local:5000`. Leave credentials blank and
   SSL validation off. Check for `camera.garage` and `camera.doorbell`.
2. In the iPhone Home Assistant Companion app, add the rebuilt server using
   `https://ha.home.justinricheson.com`, sign in and allow notifications.
3. Match the notification action in [automations.yaml](files/automations.yaml)
   to the registered iPhone. Rerun the HA installer after edits.
4. In **Developer tools → Actions**, send a test message using
   `notify.mobile_app_justin_s_iphone`.

## Verify

1. After connecting MQTT and Frigate, restart **Home Assistant** from **Settings
   → System** so startup triggers load with the integrations available.
2. Confirm the expected automations are enabled in **Settings → Automations & scenes**.
   Check both Home tiles, press remote button 1 to toggle Lamp, and check the
   sunset-on and midnight-off automations target Lamp.
3. Trigger a real garage or doorbell Frigate alert. Confirm the iPhone receives
   a thumbnail and tapping it opens the camera.
