#!/bin/sh

# One-time model pull; needs egress. Serving can then use an internal network.
podman run --rm \
  --network "${INKLING_PULL_NETWORK:-podman}" \
  -v inkling-d3-cache:/root/.config/flm \
  localhost/ciru-inkling:d3-lite pull d3:lite
