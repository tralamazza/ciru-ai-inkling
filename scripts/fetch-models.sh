#!/bin/bash

# Download the CIRU checkpoint and the DFlash 2 drafter with the Hugging Face CLI
# that already ships in the combined image: no host Python, no host `hf`.
set -eu

image="${INKLING_COMBINED_IMAGE:?INKLING_COMBINED_IMAGE is required (run via make)}"
model_dir="${INKLING_MODEL_DIR:-$HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151}"
dflash2_dir="${INKLING_DFLASH2_DIR:-$HOME/models/Inkling-2-Mini-DFlash2}"

stock_cfg="$model_dir/config.json"
stock_weights="$model_dir/model-00001-of-00001.safetensors"
drafter_cfg="$dflash2_dir/config.json"
drafter_weights="$dflash2_dir/model.safetensors"

complete() {
  [ -s "$stock_cfg" ] && [ -s "$stock_weights" ] &&
    [ -s "$drafter_cfg" ] && [ -s "$drafter_weights" ]
}

if complete; then
  echo "models: CIRU checkpoint and DFlash 2 drafter already present; nothing to do"
  echo "models: ${model_dir}"
  echo "models: ${dflash2_dir}"
  exit 0
fi

if ! podman image exists "$image"; then
  echo "models: image ${image} is missing; run make image or make build" >&2
  exit 1
fi

mkdir -p "$model_dir" "$dflash2_dir"

env_args=()
if [ -n "${HF_TOKEN:-}" ]; then
  env_args=(-e HF_TOKEN)
fi

echo "models: downloading jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151 (~24 GB) into ${model_dir}"
podman run --rm "${env_args[@]}" \
  -v "$model_dir:/models/inkling" \
  --entrypoint /opt/venv/bin/hf "$image" \
  download jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151 --local-dir /models/inkling

echo "models: downloading incoai/Inkling-2-Mini-DFlash2 (~945 MB) into ${dflash2_dir}"
podman run --rm "${env_args[@]}" \
  -v "$dflash2_dir:/models/dflash2" \
  --entrypoint /opt/venv/bin/hf "$image" \
  download incoai/Inkling-2-Mini-DFlash2 --local-dir /models/dflash2

missing=()
for f in "$stock_cfg" "$stock_weights" "$drafter_cfg" "$drafter_weights"; do
  [ -s "$f" ] || missing+=("$f")
done

if [ "${#missing[@]}" -gt 0 ]; then
  echo "models: download incomplete; missing:" >&2
  printf '  %s\n' "${missing[@]}" >&2
  echo "models: re-run make models (set HF_TOKEN if the repos are gated)" >&2
  exit 1
fi

echo "models: ready"
echo "models: ${model_dir}"
echo "models: ${dflash2_dir}"
