# ciru-ai-inkling

Podman packaging for [Inkling 2 Mini CIRU Halo Agent (`gfx1151`)](https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) **v1.7.0** on AMD Ryzen AI Max+ Strix Halo, with exactly **two images**:

- `Containerfile` — **pure CIRU**: Ubuntu 24.04 + CPython 3.12 venv, pinned ROCm vLLM wheel (`vllm==0.34.0+rocm100`), pinned Transformers deps, upstream `v1.7.0` installed into `/opt/ciru`. GPU only.
- `Containerfile.combined` — **CIRU + D3 Lite**: the released CIRU image plus bundled XRT/FastFlowLM on the NPU, one supervisor, ports `8081` and `52625`, both GPU and NPU devices.

Files:

- `Makefile` — `make quickstart`, `make quickstart-build`, and every other target below.
- `scripts/` — preflight, network, model download, status, service install, publish.
- `Containerfile` — pure CIRU image.
- `serve_inkling.sh` — pure CIRU launcher (`/dev/kfd`, `/dev/dri`, model + DFlash 2 mounts, `8081:18753`).
- `Containerfile.combined` — combined image built on `localhost/ciru-inkling:1.7.0`.
- `combined-entrypoint.sh` — starts D3 first, waits for `/v1/systemone/models`, then CIRU; exits if either server exits.
- `serve_combined.sh` / `pull_combined.sh` / `wait_combined.sh` — combined launcher, one-time d3 model pull, and both-endpoint readiness gate.
- `omp-models.strix-npu-judge.yml` — omp provider fragment for `npu-d3/d3:lite`.
- `npu-d3-judge.md` — combined image build/run, systemd, and omp auto how-to.

## Prerequisites

Strix Halo host with a working `amdgpu`/ROCm stack (`/dev/kfd`, `/dev/dri/renderD128`), an
XDNA2 NPU (kernel 7.0+, `amdxdna`, firmware 1.1+, `/dev/accel/accel0`), rootless `podman` ≥ 5,
`curl`, unlimited memlock (`ulimit -l` → `unlimited`), your user in the `render` group, and
~70 GiB free for the 21.4 GB image, the 21 GB checkpoint, the 945 MB drafter, and the d3 cache.
Images, weights, and the decision model all come from public sources.

```sh
make doctor    # read-only; prints PASS/FAIL per check and the fix for each FAIL
```

The containers join the network named by `INKLING_NETWORK` (default `inkling-net`); a dedicated
**internal** bridge keeps them off the LAN/WAN (weights and the d3 cache are local):

```sh
make network   # podman network create --driver bridge --internal inkling-net
```

## Quickstart (combined, prebuilt)

```sh
git clone https://github.com/tralamazza/ciru-ai-inkling.git
cd ciru-ai-inkling
make quickstart
# optional persistence:
make install-service
make status
```

`make quickstart` runs `make doctor` and stops on any FAIL, creates the internal network, pulls
the prebuilt combined image `ghcr.io/tralamazza/ciru-ai-inkling:1.7.0-d3` (~21.4 GB, published
from a local `make build` with `make publish`), validates the NPU stack inside it, downloads the
CIRU checkpoint (~21 GB) and the DFlash 2 drafter (~945 MB) into `~/models` with the image's own
Hugging Face CLI, pulls the `d3:lite` decision model once (needs egress), then runs one container
in the foreground: CIRU on `8081`, the D3 Lite judge on `52625`. Ctrl-C stops it.

- `make quickstart-build` — the no-registry path: builds the pure (~20.9 GB) and combined
  (~21.4 GB) images locally, then runs the same models → d3 → serve steps against the local tag.
  Use it when the prebuilt image is not published yet or not reachable (`make image` says so).
- `make help` — every target; `make doctor` — the preflight again, any time.
- `make status` / `make logs` / `make down` — check, follow, and stop the running server.
- `make install-service` — persist it as `inkling-combined.service` (system unit, rootless podman
  as your user, `Restart=on-failure`); `make uninstall-service` removes the unit only.

## Manual / development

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

## Service

```sh
make install-service                  # writes and enables inkling-combined.service, waits for both endpoints
NETWORK=my-net make install-service   # same, on a host with its own internal bridge
make status                           # CIRU + D3 endpoint checks and the container line
make down                             # stops the service, or the container if no unit exists
```

`make install-service` bakes the `make` command line (`NETWORK`, `IMAGE_COMBINED`,
`MODEL_DIR`, `DFLASH2_DIR`) into the unit, runs `REPO/serve_combined.sh` as the podman user, and
enables linger so the unit starts at boot without a login. It refreshes the unit if it is already
installed and restarts it if it was active.

## omp auto judge

Merge `omp-models.strix-npu-judge.yml` under the top-level `providers:` key of `~/.omp/agent/models.yml`, replacing `HOST`. Add `judge: npu-d3/d3:lite` while preserving your existing roles, then:

```sh
omp config set defaultThinkingLevel auto
omp models --kind judge          # must show npu-d3/d3:lite
```

The provider uses the combined image's `52625` endpoint. The endpoint has no auth: trusted LAN or an SSH tunnel. See [`npu-d3-judge.md`](npu-d3-judge.md).

## Third-party licenses and attribution

The combined image bundles closed-source FastFlowLM NPU binaries from the pinned `ROCm/FastFlowLM` release (redistribution is permitted for unmodified binaries with the license included), XRT userspace from the `lemonade-team` PPA, and the vLLM, torch, triton, Hugging Face, and ROCm SDK wheels. Every license text ships inside the image; `/opt/ciru/notices/NOTICE` indexes them, and it carries the AMD ROCm MIT text and the XRT NOTICE that the Ubuntu base's `dpkg path-exclude` would otherwise drop. `dpkg -V fastflowlm` inside the image reports no modified files, which is FastFlowLM's redistribution condition.

This repository is unofficial and is not affiliated with or endorsed by AMD or any other rights holder. `AMD`, `Ryzen AI`, `FastFlowLM`, `Inkling`, and `CIRU` are names of their respective owners. Model weights and the `d3:lite` decision model are downloaded at runtime and are not redistributed in these images.

## Upgrade

Bump the `git clone --branch` tag in `Containerfile`, rebuild the pure image, then rebuild the combined image with the same `CIRU_TAG`. Refresh the fitted weights at the same time: v1.7.0 replaces `optimized-weights/final-layers/layer20–23-c1.safetensors` (new hashes in the upstream `WEIGHTS.sha256`) and drops the `optimized-weights/experts` L6/12/17 bank; `serve.sh` still enables that bank when the directory exists, so remove or rename it. The base checkpoint is unchanged. Re-fetch the changed files from the [Hugging Face bundle](https://huggingface.co/jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151) and verify them before serving.
