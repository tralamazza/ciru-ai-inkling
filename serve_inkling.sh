#!/bin/sh

# Podman network to join; set INKLING_NETWORK to attach the server elsewhere.
NETWORK=${INKLING_NETWORK:-podman}
MODEL_DIR=${INKLING_MODEL_DIR:-$HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151}
DFLASH2_DIR=${INKLING_DFLASH2_DIR:-$HOME/models/Inkling-2-Mini-DFlash2}

podman run --rm \
  --name inkling \
  --network "$NETWORK" \
  --device /dev/kfd \
  --device /dev/dri \
  --group-add keep-groups \
  --ulimit memlock=-1:-1 \
  --shm-size=8g \
  -p 8081:18753 \
  -v "$MODEL_DIR:/models/inkling:ro" \
  -v "$DFLASH2_DIR:/models/dflash2:ro" \
  -e INKLING_DFLASH2_MODEL=/models/dflash2 \
  -v inkling-cache:/root/.cache:nocopy \
  localhost/ciru-inkling:1.7.0
