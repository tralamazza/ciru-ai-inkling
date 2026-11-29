#!/bin/sh

# Podman network to join; the model must already be in inkling-d3-cache.
NETWORK=${INKLING_NETWORK:-podman}

podman run --rm \
  --name inkling-d3 \
  --replace \
  --network "$NETWORK" \
  --device /dev/accel/accel0 \
  --ulimit memlock=-1:-1 \
  -p 52625:52625 \
  -v inkling-d3-cache:/root/.config/flm \
  localhost/ciru-inkling:d3-lite "$@"
