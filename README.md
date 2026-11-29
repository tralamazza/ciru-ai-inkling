# ciru-ai-inkling

Podman packaging for [Inkling 2 Mini CIRU Halo Agent (`gfx1151`)](https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) **v1.7.0** on AMD Ryzen AI Max+ Strix Halo.

- `Containerfile` — Ubuntu 24.04 + CPython 3.12 venv, pinned ROCm vLLM wheel (`vllm==0.34.0+rocm100`), pinned Transformers deps, upstream `v1.7.0` cloned and installed via `scripts/install.sh` into `/opt/ciru`.
- `serve_inkling.sh` — host launcher (`podman run`): `/dev/kfd` + `/dev/dri`, model and DFlash 2 drafter mounts, port `8081:18753`, podman network from `INKLING_NETWORK` (default `podman`).

## Prerequisites

- AMD Strix Halo host with a working `amdgpu`/ROCm stack (`/dev/kfd`, `/dev/dri/renderD128`).
- `podman` ≥ 5. The container joins the network named by `INKLING_NETWORK`; a dedicated **internal** bridge keeps it off the LAN/WAN (weights are bind-mounted, so the server needs no egress):

  ```sh
  podman network create --driver bridge --internal inkling-net
  ```
- Weights on the host:
  - `~/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151` (release checkpoint + bundled `mtp.safetensors`)
  - `~/models/Inkling-2-Mini-DFlash2` — optional DFlash 2 drafter:

    ```sh
    hf download incoai/Inkling-2-Mini-DFlash2 --local-dir ~/models/Inkling-2-Mini-DFlash2
    ```

## Build

```sh
podman build -t localhost/ciru-inkling:1.7.0 .
```

## Run

```sh
podman network create --driver bridge --internal inkling-net   # once
INKLING_NETWORK=inkling-net ./serve_inkling.sh
```

Server: `http://localhost:8081` (`/v1`), model id `main`, default context 524288, KV budget 32768 MiB, vision + tools + prefix cache, DFlash 2 speculation enabled by `-e INKLING_DFLASH2_MODEL=/models/dflash2`. Serving options come from the image `CMD`; override by passing `--model /models/inkling …` after the image tag.

## Upgrade

Bump the `git clone --branch` tag in `Containerfile`, rebuild, and update the tag in `serve_inkling.sh`. Refresh the fitted weights at the same time: v1.7.0 replaces `optimized-weights/final-layers/layer20–23-c1.safetensors` (new hashes in the upstream `WEIGHTS.sha256`) and drops the `optimized-weights/experts` L6/12/17 bank; `serve.sh` still enables that bank when the directory exists, so remove or rename it. The base checkpoint is unchanged. Re-fetch the changed files from the [Hugging Face bundle](https://huggingface.co/jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) and verify them before serving.
