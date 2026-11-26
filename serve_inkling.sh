#!/bin/sh

# Podman network to join; set INKLING_NETWORK to attach the server elsewhere.
NETWORK=${INKLING_NETWORK:-podman}

podman run --rm \
  --name inkling \
  --network "$NETWORK" \
  --device /dev/kfd \
  --device /dev/dri \
  --group-add keep-groups \
  --ulimit memlock=-1:-1 \
  --shm-size=8g \
  -p 8081:18753 \
  -v "$HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151:/models/inkling:ro" \
  -v "$HOME/models/Inkling-2-Mini-DFlash2:/models/dflash2:ro" \
  -e INKLING_DFLASH2_MODEL=/models/dflash2 \
  -v inkling-cache:/root/.cache:nocopy \
  localhost/ciru-inkling:1.6.0
