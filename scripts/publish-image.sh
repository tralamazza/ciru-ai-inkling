#!/bin/bash

# Maintainer only: push the locally built combined image to GHCR. The pure image
# stays source-built. The GHCR package must be made public in GitHub package
# settings; this script cannot do that.
set -eu

: "${GHCR_USER:?set GHCR_USER to the GitHub user that owns the package}"
: "${GHCR_TOKEN:?set GHCR_TOKEN to a token with write:packages}"

local_image="${LOCAL_COMBINED:-localhost/ciru-inkling:1.7.0-d3}"
public_image="${PUBLIC_COMBINED:-ghcr.io/tralamazza/ciru-ai-inkling:1.7.0-d3}"

if ! podman image exists "$local_image"; then
  echo "publish: ${local_image} is missing; build it with make build first" >&2
  exit 1
fi

# Keep the registry credential out of the persisted auth store: log in to a
# throwaway authfile and delete it on exit, so the token never outlives the push.
authfile="$(mktemp)"
printf '{}' >"$authfile"
trap 'rm -f "$authfile"' EXIT HUP INT TERM

printf '%s' "$GHCR_TOKEN" | podman login ghcr.io -u "$GHCR_USER" \
  --authfile "$authfile" --password-stdin

podman tag "$local_image" "$public_image"
podman push --authfile "$authfile" "$public_image"

digest=$(podman image inspect --format '{{.Digest}}' "$public_image")
echo
echo "published ${public_image}"
echo "manifest digest ${digest}"
echo "pulls as: make image   (Image=${public_image})"
echo "make the GHCR package public in GitHub package settings; guest pulls need no credentials"
