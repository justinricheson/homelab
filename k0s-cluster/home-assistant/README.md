# Home Assistant fresh install

Use this checklist for an empty HA volume. If you restored the HA volume, check
**Settings → Devices & services** first and skip anything already configured.

## Install and sign in

1. For a cluster rebuild, run `./k0s-cluster/install.sh` from the repo root.
   It installs Authelia, Mosquitto, Zigbee2MQTT and Frigate before HA. If only
   HA needs rebuilding, run `./k0s-cluster/home-assistant/install.sh`.
2. Open [Home Assistant](https://ha.home.justinricheson.com/). The installer
   creates the local owner from KeePass `user-01-username` and `user-01-password`.
   Finish any remaining onboarding with that account. Keep local login available.
   If the installer deferred owner reconciliation during onboarding, rerun the HA installer.
3. Try **Login with Authelia** in a private window. The first login links the
   matching local username. If denied, check `user-01` has the `home-assistant`
   group in [Authelia](../authelia/files/users.json) and the usernames match exactly.
4. Check [Home](https://ha.home.justinricheson.com/homelab-home/). If your profile
   overrides the system default, select Home in your profile. [Core settings](files/core.yaml)
   use Central time and an approximate location for sunset. Check the Home zone
   during onboarding if you use phone presence. For weather, add **Meteorologisk
   institutt (Met.no)** if onboarding didn't add it.

The installer supplies the Home dashboard, declarative automations, and the OIDC and
Frigate integration files. The connections below can be added afterward.
Until then, tiles may show unavailable, MQTT triggers may be inactive, and
phone alerts won't work. Don't recreate the automations in the UI.

## Connect MQTT and restore the bedroom controls

1. In **Settings → Devices & services → Add integration → MQTT**, choose
   manual broker setup if prompted. Use `mosquitto.mosquitto.svc.cluster.local`,
   port `1883`, TCP, MQTT 5, keepalive 60 seconds, TLS off. Leave username
   and password blank. The [internal listener](../mosquitto/templates/configmap.yaml)
   allows anonymous connections.
2. Restore Zigbee2MQTT's device database and coordinator if needed. Otherwise
   pair the devices and give them the friendly names below. Enable
   [Home Assistant discovery](https://www.zigbee2mqtt.io/guide/usage/integrations/home_assistant.html)
   in Zigbee2MQTT. If devices are missing, restart Zigbee2MQTT to republish discovery.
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
3. In **Developer tools → Actions**, send a test message using
   `notify.mobile_app_justin_s_iphone`. If the phone registered under another
   action name, update [automations.yaml](files/automations.yaml) to match
   and rerun the HA installer.

## Grafana alert notifications

Grafana publishes alerts to the internal MQTT broker. Home Assistant sends
firing, repeat, and resolved notifications to the iPhone. Grafana repeats a
still-firing alert every 24 hours. The first run after installing the new
timestamped status topics may show stale until fresh status arrives.

## Verify

1. After connecting MQTT and Frigate, restart **Home Assistant** from **Settings
   → System** so startup triggers load with the integrations available.
2. Confirm the expected automations are enabled in **Settings → Automations & scenes**.
   Check both Home tiles, press remote button 1 to toggle Lamp, and check the
   sunset-on and midnight-off automations target Lamp.
3. Trigger a real garage or doorbell Frigate alert. Confirm the iPhone receives
   a thumbnail and tapping it opens the camera. **Run actions** alone lacks
   the MQTT review payload the notification template needs.
