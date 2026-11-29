#!/bin/sh

# One-time d3:lite pull for the combined image; needs egress.
podman run --rm \
  --network "${INKLING_PULL_NETWORK:-podman}" \
  --entrypoint /usr/bin/flm \
  -v "${INKLING_D3_CACHE:-inkling-d3-cache}:/root/.config/flm" \
  "${INKLING_COMBINED_IMAGE:-localhost/ciru-inkling:1.7.0-d3}" pull d3:lite
