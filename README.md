# ciru-ai-inkling

Podman packaging for [Inkling 2 Mini CIRU Halo Agent (`gfx1151`)](https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) **v1.7.0** on AMD Ryzen AI Max+ Strix Halo.

- `Containerfile` — Ubuntu 24.04 + CPython 3.12 venv, pinned ROCm vLLM wheel (`vllm==0.34.0+rocm100`), pinned Transformers deps, upstream `v1.7.0` cloned and installed via `scripts/install.sh` into `/opt/ciru`.
- `serve_inkling.sh` — host launcher (`podman run`): `/dev/kfd` + `/dev/dri`, model and DFlash 2 drafter mounts, port `8081:18753`, podman network from `INKLING_NETWORK` (default `podman`).
- `Containerfile.d3` — optional **sibling** image for a local D3 Lite NPU judge: Ubuntu 24.04 + matching XRT + FastFlowLM, endpoint `:52625`, own `inkling-d3-cache` volume. The default CIRU image is unchanged.
- `serve_d3.sh` / `pull_d3.sh` / `wait_d3.sh` — podman launcher (`/dev/accel/accel0`, unlimited memlock, `52625:52625`), one-time model pull, health gate.
- `Containerfile.combined` — optional **combined** image: the released CIRU image plus the D3 Lite stack, one container and one supervisor, ports `8081`/`52625`, both GPU and NPU devices. The default image is unchanged.
- `serve_combined.sh` / `pull_combined.sh` — combined launcher and one-time model pull.
- `ciru-d3.service` — optional systemd user unit for the NPU judge.
- `omp-models.strix-npu-judge.yml` — omp provider fragment for `npu-d3/d3:lite`.
- `npu-d3-judge.md` — build, run, systemd, and omp auto how-to.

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

## Optional NPU judge (D3 Lite)

A separate optional image provides a local Jev-like decision model for omp auto thinking on
the XDNA2 NPU. It runs next to CIRU, uses `/dev/accel/accel0` instead of the GPU, and does not
change the default image:

```sh
podman build --format docker -f Containerfile.d3 -t localhost/ciru-inkling:d3-lite .
./pull_d3.sh                                     # one-time; needs egress
INKLING_NETWORK=inkling-net ./serve_d3.sh
```

The endpoint is `http://HOST:52625/v1/systemone` (model `d3:lite`). Wire omp with
`omp-models.strix-npu-judge.yml` plus a `judge: npu-d3/d3:lite` role and
`defaultThinkingLevel: auto`. The container carries its own matching XRT/FLM user space, so
the host only needs the `amdxdna` driver, firmware, and device. Full prerequisites, the
systemd unit, the SSH tunnel, and the omp test are in
[`npu-d3-judge.md`](npu-d3-judge.md). The d3 image is a sibling, not a replacement; the
default `Containerfile` and `serve_inkling.sh` are unchanged.

### Combined image (optional)

For a literal one-container form, build the combined tag from the default CIRU image:

```sh
podman build -t localhost/ciru-inkling:1.7.0 .                         # if not already built
podman build --format docker -f Containerfile.combined \
  --build-arg CIRU_TAG=1.7.0 -t localhost/ciru-inkling:1.7.0-d3 .
./pull_combined.sh                                                     # one-time; needs egress
INKLING_NETWORK=inkling-net ./serve_combined.sh
```

The combined entrypoint starts D3 Lite first, waits for its models endpoint, then starts
CIRU, and stops the container if either exits. It needs `/dev/kfd`, `/dev/dri`,
`/dev/accel/accel0`, the CIRU weights, and the d3 cache; it publishes CIRU on `8081` and the
judge on `52625`. The omp wiring is unchanged.
Do not run it alongside `serve_inkling.sh`, `serve_d3.sh`, or a host D3 service: they share
the ports/devices. The combined image is another optional tag; the default image and
launcher are untouched. Details and the healthcheck are in
[`npu-d3-judge.md`](npu-d3-judge.md#combined-image-optional).

## Upgrade

Bump the `git clone --branch` tag in `Containerfile`, rebuild, and update the tag in `serve_inkling.sh`. Refresh the fitted weights at the same time: v1.7.0 replaces `optimized-weights/final-layers/layer20–23-c1.safetensors` (new hashes in the upstream `WEIGHTS.sha256`) and drops the `optimized-weights/experts` L6/12/17 bank; `serve.sh` still enables that bank when the directory exists, so remove or rename it. The base checkpoint is unchanged. Re-fetch the changed files from the [Hugging Face bundle](https://huggingface.co/jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) and verify them before serving.
