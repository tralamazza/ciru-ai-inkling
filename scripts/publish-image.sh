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

# What clients resolve is the registry's manifest digest. podman's local .Digest
# is the manifest it built, and a registry may re-serialize it, so ask GHCR.
registry_digest=unknown
case "$public_image" in
  ghcr.io/*)
    if command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
      repo="${public_image%%:*}"
      repo="${repo#ghcr.io/}"
      tag="${public_image##*:}"
      token=""
      token=$(curl -fsS "https://ghcr.io/token?scope=repository:${repo}:pull&service=ghcr.io" 2>/dev/null |
        jq -r '.token // empty' 2>/dev/null || true)
      if [ -n "$token" ]; then
        registry_digest=$(curl -fsSI -H "Authorization: Bearer ${token}" \
          -H 'Accept: application/vnd.docker.distribution.manifest.v2+json' \
          "https://ghcr.io/v2/${repo}/manifests/${tag}" 2>/dev/null |
          awk 'tolower($1) == "docker-content-digest:" { print $2 }' | tr -d '\r')
        [ -n "$registry_digest" ] || registry_digest=unknown
      fi
    fi
    ;;
esac

config_digest=$(podman image inspect --format '{{.Id}}' "$public_image")
local_digest=$(podman image inspect --format '{{.Digest}}' "$public_image")
echo
echo "published ${public_image}"
echo "registry manifest digest ${registry_digest}   <- what clients resolve"
echo "local manifest digest   ${local_digest}   <- built here; may differ after registry re-serialization"
echo "config digest           ${config_digest}   <- image content; must match the build"
echo "pulls as: make image   (Image=${public_image})"
echo "make the GHCR package public in GitHub package settings; guest pulls need no credentials"
