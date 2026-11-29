#!/bin/sh

# Idempotent internal bridge for serving. Model and d3:lite pulls stay on the
# default podman network, which has egress.
set -eu

network="${INKLING_NETWORK:-inkling-net}"

if podman network exists "$network"; then
  echo "network: ${network} exists"
else
  podman network create --driver bridge --internal "$network"
  echo "network: created ${network}"
fi
