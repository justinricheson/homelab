#!/bin/bash

: "${K0S_COMPONENT:?Run ./k0s-cluster/install.sh telegraf}"

VERSION_TELEGRAF_HELM=1.8.79 # https://github.com/influxdata/helm-charts - helm search repo influxdata/telegraf --versions | grep -v 'alpha\|beta\|rc' | head -5
VERSION_TELEGRAF_IMG=1.40.4-alpine # https://hub.docker.com/_/telegraf - curl -s "https://hub.docker.com/v2/repositories/library/telegraf/tags?page_size=100" | jq -r '.results[].name' | grep -E '^1\.[0-9]+\.[0-9]+-alpine$' | sort -V | tail -5

helm repo add influxdata https://helm.influxdata.com

"$DIR/scripts/apply-secrets.sh"
helm upgrade telegraf influxdata/telegraf \
  --version $VERSION_TELEGRAF_HELM \
  --set image.tag=$VERSION_TELEGRAF_IMG \
  --set-string "config.inputs[0].mqtt_consumer.servers[0]=$MQTT_TCP_URI" \
  --values $DIR/values.yaml \
  --namespace telegraf \
  --create-namespace \
  --install
