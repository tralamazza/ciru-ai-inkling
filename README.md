# ciru-ai-inkling

Podman packaging for [Inkling 2 Mini CIRU Halo Agent (`gfx1151`)](https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) **v1.7.0** on AMD Ryzen AI Max+ Strix Halo, with exactly **two images**:

- `Containerfile` — **pure CIRU**: Ubuntu 24.04 + CPython 3.12 venv, pinned ROCm vLLM wheel (`vllm==0.34.0+rocm100`), pinned Transformers deps, upstream `v1.7.0` installed into `/opt/ciru`. GPU only.
- `Containerfile.combined` — **CIRU + D3 Lite**: the released CIRU image plus bundled XRT/FastFlowLM on the NPU, one supervisor, ports `8081` and `52625`, both GPU and NPU devices.

Files:

- `Containerfile` — pure CIRU image.
- `serve_inkling.sh` — pure CIRU launcher (`/dev/kfd`, `/dev/dri`, model + DFlash 2 mounts, `8081:18753`).
- `Containerfile.combined` — combined image built on `localhost/ciru-inkling:1.7.0`.
- `combined-entrypoint.sh` — starts D3 first, waits for `/v1/systemone/models`, then CIRU; exits if either server exits.
- `serve_combined.sh` / `pull_combined.sh` / `wait_combined.sh` — combined launcher, one-time d3 model pull, and both-endpoint readiness gate.
- `omp-models.strix-npu-judge.yml` — omp provider fragment for `npu-d3/d3:lite`.
- `npu-d3-judge.md` — combined image build/run, systemd, and omp auto how-to.

## Prerequisites

- AMD Strix Halo host with a working `amdgpu`/ROCm stack (`/dev/kfd`, `/dev/dri/renderD128`).
- For the combined image only: XDNA2 NPU with kernel 7.0+, `amdxdna`, firmware 1.1+, and `/dev/accel/accel0`.
- `podman` ≥ 5. The containers join the network named by `INKLING_NETWORK`; a dedicated **internal** bridge keeps them off the LAN/WAN (weights and the d3 cache are local):

  ```sh
  podman network create --driver bridge --internal inkling-net
  ```
- Weights on the host:
  - `~/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151` (release checkpoint + bundled `mtp.safetensors`)
  - `~/models/Inkling-2-Mini-DFlash2` — optional DFlash 2 drafter:

    ```sh
    hf download incoai/Inkling-2-Mini-DFlash2 --local-dir ~/models/Inkling-2-Mini-DFlash2
    ```
- Combined image: `curl` on the host for `wait_combined.sh`, unlimited memlock for the user/session, and the `d3:lite` model in the `inkling-d3-cache` volume.

## Build

```sh
podman build -t localhost/ciru-inkling:1.7.0 .

podman build --format docker -f Containerfile.combined \
  --build-arg CIRU_TAG=1.7.0 -t localhost/ciru-inkling:1.7.0-d3 .
```

`--format docker` keeps the combined image's `HEALTHCHECK`; the OCI format Podman uses by default drops it. The default pure CIRU image is unchanged.

## Pure CIRU

```sh
podman network create --driver bridge --internal inkling-net   # once
INKLING_NETWORK=inkling-net ./serve_inkling.sh
```

Server: `http://localhost:8081` (`/v1`), model id `main`, default context 524288, KV budget 32768 MiB, vision + tools + prefix cache, DFlash 2 speculation enabled by `-e INKLING_DFLASH2_MODEL=/models/dflash2`. Serving options come from the image `CMD`; override by passing `--model /models/inkling …` after the image tag.

## Combined CIRU + D3 Lite

```sh
./pull_combined.sh                                     # one-time; needs egress
INKLING_NETWORK=inkling-net ./serve_combined.sh
```

One container publishes CIRU on `8081` and the D3 Lite judge on `52625`; it needs `/dev/kfd`, `/dev/dri`, `/dev/accel/accel0`, the CIRU weights, and the d3 cache. The entrypoint starts D3 first, waits for `/v1/systemone/models`, then starts CIRU, and stops the container if either server exits. A missing NPU, model cache, or CIRU weight fails the whole container; use the pure CIRU image when the judge is not wanted.

Do not run the combined container alongside `serve_inkling.sh` or a host-native D3 service: ports 8081/52625 and the devices are shared. Full commands, the systemd unit, and the omp auto test are in [`npu-d3-judge.md`](npu-d3-judge.md).

## omp auto judge

Merge `omp-models.strix-npu-judge.yml` under the top-level `providers:` key of `~/.omp/agent/models.yml`, replacing `HOST`. Add `judge: npu-d3/d3:lite` while preserving your existing roles, then:

```sh
omp config set defaultThinkingLevel auto
omp models --kind judge          # must show npu-d3/d3:lite
```

The provider uses the combined image's `52625` endpoint. The endpoint has no auth: trusted LAN or an SSH tunnel. See [`npu-d3-judge.md`](npu-d3-judge.md).

## Upgrade

Bump the `git clone --branch` tag in `Containerfile`, rebuild the pure image, then rebuild the combined image with the same `CIRU_TAG`. Refresh the fitted weights at the same time: v1.7.0 replaces `optimized-weights/final-layers/layer20–23-c1.safetensors` (new hashes in the upstream `WEIGHTS.sha256`) and drops the `optimized-weights/experts` L6/12/17 bank; `serve.sh` still enables that bank when the directory exists, so remove or rename it. The base checkpoint is unchanged. Re-fetch the changed files from the [Hugging Face bundle](https://huggingface.co/jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) and verify them before serving.
