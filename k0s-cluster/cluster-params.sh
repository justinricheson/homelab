#!/usr/bin/env bash

# Shared, non-secret network and cluster parameters used by component installers.
IP_GATEWAY=10.10.0.1
IP_PROXY=10.10.0.10
IP_DNS=10.10.0.11
IP_MQTT=10.10.0.12
IP_NAS=10.10.0.50
IP_CAM_DOORBELL=10.10.0.100
IP_CAM_GARAGE=10.20.0.100
LB_IP_RANGE="10.10.0.10-10.10.0.19"

DOMAIN_HOME=home.justinricheson.com
DOMAIN_WILDCARD="*.$DOMAIN_HOME"
TIMEZONE=America/Chicago

NAS_SHARE_BACKUP=backup
NAS_SHARE_BACKUP_SMB_URI="//$IP_NAS/$NAS_SHARE_BACKUP"
NAS_SHARE_BACKUP_CIFS_URI="cifs://$IP_NAS/$NAS_SHARE_BACKUP"

MQTT_HOST=mosquitto.mosquitto.svc.cluster.local
MQTT_PORT=1883
MQTT_URI="mqtt://$MQTT_HOST:$MQTT_PORT"
MQTT_TCP_URI="tcp://$MQTT_HOST:$MQTT_PORT"
