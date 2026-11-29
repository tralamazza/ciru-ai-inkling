# Combined CIRU + D3 Lite image and omp judge

This repo builds exactly two images:

- **pure CIRU** from `Containerfile` — the GPU/vLLM server, no NPU code;
- **combined CIRU + D3 Lite** from `Containerfile.combined` — the released CIRU image plus
  bundled XRT/FastFlowLM and a fail-fast supervisor.

The combined image is the only D3 form in the repo. It needs `/dev/accel/accel0` in addition
to the GPU devices, publishes CIRU on `8081` and D3 on `52625`, and runs both servers in one
container. The default pure image and `serve_inkling.sh` are unchanged.

## Quickstart

The prebuilt combined image is public:
`ghcr.io/tralamazza/ciru-ai-inkling:1.7.0-d3` (~21.4 GB, the local build pushed unchanged).

```sh
git clone https://github.com/tralamazza/ciru-ai-inkling.git
cd ciru-ai-inkling
make quickstart
```

`make quickstart` is `make doctor` → `make network` → `make image` → `make npu-check` →
`make models` → `make d3` → `make up`, stopping at the first failure:

- `doctor` — read-only preflight of arch, kernel, devices, `amdxdna`, render group, memlock,
  rootless podman, free space at the podman graph root and `~/models`, ports `8081`/`52625`,
  the network, the model directories, and the image. It FAILs if a combined container or the
  `inkling-combined` unit is already running, so it never replaces a live server.
- `network` — creates the internal bridge `INKLING_NETWORK` (default `inkling-net`).
- `image` — pulls the prebuilt combined image.
- `npu-check` — `flm validate` inside the image: `/dev/accel/accel0`, firmware, `amdxdna`,
  `Memlock Limit: infinity`.
- `models` — downloads the CIRU checkpoint (~21 GB) and the DFlash 2 drafter (~945 MB) into
  `MODEL_DIR` / `DFLASH2_DIR` with the image's own Hugging Face CLI (`/opt/venv/bin/hf`), so no
  host Python or `hf` is needed. Skips when all four required files exist; pass `HF_TOKEN` for
  gated mirrors.
- `d3` — one-time `d3:lite` pull into the `inkling-d3-cache` volume; needs egress.
- `up` — runs the combined container in the foreground; Ctrl-C stops it.

`make quickstart-build` is the no-registry path: it builds the pure and combined images
locally, then runs the same `models` → `d3` → `up` steps against
`localhost/ciru-inkling:1.7.0-d3`.

After `make status` reports both endpoints, persist it with `make install-service` (see
[systemd](#systemd)). `make help` lists every target.

## Requirements

- AMD Strix Halo with working GPU `/dev/kfd` and `/dev/dri`; the combined image also needs the
  XDNA2 NPU with kernel 7.0+, `amdxdna`, firmware 1.1+, and `/dev/accel/accel0`.
- Podman ≥ 5; rootless is fine. The combined launcher passes `--ulimit memlock=-1:-1`; the
  user/session must allow unlimited locked memory (or run rootful podman).
- `curl` on the host for `wait_combined.sh`, `make status`, and `make install-service`.
- ~70 GiB free for the image, the checkpoint, the drafter, and the d3 cache.
- The CIRU weights and DFlash 2 drafter — `make models` downloads both; public, so no token.

Check the NPU / memlock before starting:

```sh
make doctor                   # all of the above, one PASS/FAIL line per check
ls -l /dev/accel/accel0
ulimit -l                     # should be unlimited
```

## Build

Build the pure image first, then the combined image from it:

```sh
make build            # both, with the tags below
```

or by hand:

```sh
podman build -t localhost/ciru-inkling:1.7.0 .

podman build --format docker -f Containerfile.combined \
  --build-arg CIRU_TAG=1.7.0 -t localhost/ciru-inkling:1.7.0-d3 .
```

`--format docker` keeps the combined `HEALTHCHECK`; the default OCI format Podman uses drops
it. The combined image inherits the pinned CIRU base; rebuild it when the pure tag changes.
The combined image bundles XRT/FLM, so host XRT versions do not matter.

Validate the NPU stack in the combined image:

```sh
make npu-check
```

Expected output includes `/dev/accel/accel0`, the firmware version, `amdxdna`, and
`Memlock Limit: infinity`.

## Pull the decision model once

```sh
make d3               # ./pull_combined.sh
```

This stores `d3:lite` in the `inkling-d3-cache` volume and needs egress. `make quickstart` runs
it for you; it reports the model as already downloaded on later runs. If serving on an internal
network, leave the pull on the default (`podman`) network, then serve on the internal network.

## Run

```sh
make up                                      # configured image, network, and model paths
NETWORK=inkling-net ./serve_combined.sh      # by hand
```

The container publishes:

- CIRU: `http://HOST:8081/v1` (`/health`, model `main`)
- D3: `http://HOST:52625/v1/systemone` (model `d3:lite`)

`serve_combined.sh` mounts `~/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151`,
`~/models/Inkling-2-Mini-DFlash2`, the `inkling-cache` CIRU cache, and
`inkling-d3-cache`; override with `INKLING_MODEL_DIR`, `INKLING_DFLASH2_DIR`,
`INKLING_D3_CACHE`, and `INKLING_COMBINED_IMAGE` (the `make` variables `MODEL_DIR`,
`DFLASH2_DIR`, and `IMAGE_COMBINED` set the first, second, and last).

The entrypoint starts D3 first, waits for `/v1/systemone/models`, then starts CIRU; starting
both at once stalls D3 at its NPU memory reservation. It exits the container if either server
exits. A missing NPU, model cache, or CIRU weight fails the whole container rather than
leaving a half-running service. Do not run it alongside `serve_inkling.sh` or a host-native
D3 service: ports 8081/52625 and the devices are shared. Use the pure image if CIRU must stay
up without the judge.

Smoke test both endpoints — `make status` does the two checks and prints the client
coordinates, or by hand:

```sh
curl -s -o /dev/null -w 'CIRU %{http_code}\n' http://HOST:8081/health
curl -s http://HOST:8081/v1/models | head -c 300; echo
curl -s http://HOST:52625/v1/systemone/models; echo
curl -s http://HOST:52625/v1/systemone \
  -H 'Content-Type: application/json' \
  -d '{"state":"What is the capital of France?","questions":{"effort":{"type":"score","instructions":"How much reasoning effort does this need?","criteria":["minimal","low","medium","high","xhigh","max"]}}}'
```

The D3 decision is fast (~0.1 s on the NPU); the visible turn latency is CIRU generating at
the selected level.

## systemd

```sh
make install-service                            # installs, enables, waits for both endpoints
NETWORK=my-net make install-service       # host with its own internal bridge
make status
make logs
make down                                       # stops the service (or the container)
make uninstall-service                          # removes the unit; image, models, caches stay
```

`make install-service` (root via `sudo -E`) writes
`/etc/systemd/system/inkling-combined.service` — the unit name used everywhere — as
`Type=exec`, `User=` the invoking podman user, `ExecStart=REPO/serve_combined.sh`,
`ExecStartPost=REPO/wait_combined.sh`, `Restart=on-failure`, `RestartSec=15`,
`TimeoutStartSec=420`, `LimitMEMLOCK=infinity`, `Delegate=yes`, and the `make` command line
substituted for `INKLING_NETWORK`, `INKLING_COMBINED_IMAGE`, `INKLING_MODEL_DIR`, and
`INKLING_DFLASH2_DIR`. It then runs `daemon-reload`, `loginctl enable-linger` for the podman
user, `enable --now` (or `restart` when the unit was already active), prints
`systemctl status --no-pager`, and checks both endpoints. It refuses to install over a running
`inkling-combined` container — run `make down` first.

The unit is system-level because the user manager's 8 MiB hard memlock limit starves the
GPU/NPU. For a user unit instead, set `DefaultLimitMEMLOCK=infinity` in
`/etc/systemd/user.conf`, run `systemctl --user daemon-reexec`, and re-login.

## omp wiring (client)

Merge `omp-models.strix-npu-judge.yml` under the top-level `providers:` key of
`~/.omp/agent/models.yml`, replacing `HOST`. Add the judge role while preserving the existing
roles:

```yaml
modelRoles:
  default: <your-default-model>
  judge: npu-d3/d3:lite
```

and enable automatic level selection:

```sh
omp config set defaultThinkingLevel auto
omp models --kind judge          # must show npu-d3/d3:lite
```

If the box is not reachable directly, tunnel the port and use `127.0.0.1` in the provider:

```sh
ssh -N -L 52625:127.0.0.1:52625 HOST
```

Make that tunnel persistent with your client's service manager if auto should survive a
login/restart.

## Test auto

`--mode json` is JSONL; `thinkingLevel` is nested in the event stream:

```sh
omp -p --model <chat-model> --thinking auto --no-tools --no-session --mode json \
  "Write a Rust function implementing a lock-free SPSC ring buffer with Acquire/Release ordering and unit tests. Provide code only."
```

Observed through omp's judge prompt with `d3:lite`: simple “capital of France” → `low`;
coding prompts → `high`. A direct generic score question can return `low` for the same code
prompt; omp's own question and criteria drive the routing. A `:level` suffix in the model
selector or `modelRoles` pins the level and wins over `auto`; test with the plain model id.
Repeated identical prompts can reuse omp's cached classification and skip the judge.

## Notes

- The System One endpoint has no authentication. Publish it on a trusted LAN only, or keep it
  loopback and use the SSH tunnel.
- The decision model is downloaded at runtime, not baked into the image. Check the model's
  license before redistribution.
- `d3:lite` is a routing-grade decision model, not TypeSafe Jev. Its level choices should be
  calibrated against your workload before trusting `auto`; the judge is ~0.1 s, the selected
  chat effort dominates turn time.
- The combined image is fail-fast: if either CIRU or D3 exits, the container stops. Use the pure
  CIRU image when the judge is optional.
- `make publish` is maintainer-only: it tags `LOCAL_COMBINED` as `PUBLIC_COMBINED` and pushes to
  GHCR with `GHCR_USER` / `GHCR_TOKEN`. The GHCR package must be made public in GitHub package
  settings; the script cannot do that.
