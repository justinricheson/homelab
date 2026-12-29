#!/bin/bash

set -e

DIR="$(cd "$(dirname "$0")" && pwd)"
source "$DIR/../cluster-params.sh"
echo -e "\n\nInstalling metallb"
echo -e "=========================================================================================="

VERSION_METALLB_HELM=0.16.2 # https://metallb.io - helm search repo metallb/metallb --versions | grep -v 'alpha\|beta\|rc' | head -5

helm repo add metallb https://metallb.github.io/metallb

helm upgrade metallb metallb/metallb \
  --version $VERSION_METALLB_HELM \
  --values "$DIR/values.yaml" \
  --namespace metallb-system \
  --create-namespace \
  --install

helm upgrade metallb-post "$DIR/post" \
  --values "$DIR/post/values.yaml" \
  --set-string ipAddressPool.ipRange="$LB_IP_RANGE" \
  --namespace metallb-system \
  --create-namespace \
  --install
