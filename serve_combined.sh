#!/bin/sh

# One-container CIRU + D3 Lite launcher. The combined image supervises both
# servers and exits if either one exits.
NETWORK=${INKLING_NETWORK:-podman}
IMAGE=${INKLING_COMBINED_IMAGE:-localhost/ciru-inkling:1.7.0-d3}
MODEL_DIR=${INKLING_MODEL_DIR:-$HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151}
DFLASH2_DIR=${INKLING_DFLASH2_DIR:-$HOME/models/Inkling-2-Mini-DFlash2}
D3_CACHE=${INKLING_D3_CACHE:-inkling-d3-cache}

podman run --rm \
  --name inkling-combined \
  --replace \
  --network "$NETWORK" \
  --device /dev/kfd \
  --device /dev/dri \
  --device /dev/accel/accel0 \
  --group-add keep-groups \
  --ulimit memlock=-1:-1 \
  --shm-size=8g \
  -p 8081:18753 \
  -p 52625:52625 \
  -v "$MODEL_DIR:/models/inkling:ro" \
  -v "$DFLASH2_DIR:/models/dflash2:ro" \
  -e INKLING_DFLASH2_MODEL=/models/dflash2 \
  -v inkling-cache:/root/.cache:nocopy \
  -v "$D3_CACHE:/root/.config/flm" \
  "$IMAGE" "$@"
