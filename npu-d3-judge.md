# Optional NPU judge (D3 Lite)

The default image is the GPU/vLLM serving stack. Auto-thinking in omp can use a local
Jev-like decision model instead of a hosted judge. That workload needs a different device
(`/dev/accel/accel0`), a different runtime (XRT + FastFlowLM), and a different port. This
repo provides two optional forms:

- a **sibling** d3 image from `Containerfile.d3`, run next to CIRU;
- a **combined** image from `Containerfile.combined`, one container with both servers and a
  fail-fast supervisor.

The default CIRU image and `serve_inkling.sh` are unchanged.

The containers carry their own matching XRT/FLM user space. The host only needs the
`amdxdna` kernel driver, NPU firmware, and `/dev/accel`; the host's XRT package versions do
not matter.

## Requirements

- AMD Strix Halo (XDNA2 NPU) with kernel 7.0+ and the `amdxdna` driver; firmware 1.1+.
- `/dev/accel/accel0` present.
- Podman; rootless is fine. The launcher passes `--ulimit memlock=-1:-1`; the user/session
  must allow unlimited locked memory (or run rootful podman).
- `curl` on the host for `wait_d3.sh`.
- Network only for the one-time `d3:lite` model pull. Serving needs no egress.

Check the host:

```sh
ls -l /dev/accel/accel0
ulimit -l                     # should be unlimited
```

## Build

```sh
podman build --format docker -f Containerfile.d3 -t localhost/ciru-inkling:d3-lite .
```

`--format docker` keeps the `HEALTHCHECK`; the OCI format Podman uses by default drops it.
`wait_d3.sh` is the readiness gate either way.

Validate the bundled NPU stack before serving:

```sh
podman run --rm --device /dev/accel/accel0 --ulimit memlock=-1:-1 \
  localhost/ciru-inkling:d3-lite validate
```

Expected output includes `NPU: /dev/accel/accel0`, the firmware version, `amdxdna`, and
`Memlock Limit: infinity`. `FLM_VERSION` and the Ubuntu 24.04 `.deb` are pinned in the
Containerfile; XRT comes from the `lemonade-team/stable` PPA. Rebuild to pick up later
versions.

## Pull the decision model once

```sh
./pull_d3.sh
```

This stores `d3:lite` in the `inkling-d3-cache` volume. If `INKLING_NETWORK` is an internal
network, leave `pull_d3.sh` on the default (`podman`) network, then serve on the internal
network.

## Run

```sh
INKLING_NETWORK=inkling-net ./serve_d3.sh
```

Endpoint: `http://HOST:52625/v1/systemone` (model id `d3:lite`). Smoke test:

```sh
curl -s http://HOST:52625/v1/systemone/models
curl -s http://HOST:52625/v1/systemone \
  -H 'Content-Type: application/json' \
  -d '{"state":"What is the capital of France?","questions":{"effort":{"type":"score","instructions":"How much reasoning effort does this need?","criteria":["minimal","low","medium","high","xhigh","max"]}}}'
```

The decision is fast (~0.1 s on the NPU); the visible latency of an omp turn is the chat
model generating at the selected level.

Do not run this alongside another D3 server on the same host/port. The NPU serves one
request at a time.

## Combined image (optional)

The combined image starts CIRU and D3 Lite in one container. It is based on the default CIRU
image, so build that first, then the combined tag:

```sh
podman build -t localhost/ciru-inkling:1.7.0 .
podman build --format docker -f Containerfile.combined \
  --build-arg CIRU_TAG=1.7.0 -t localhost/ciru-inkling:1.7.0-d3 .
```

`--format docker` keeps the image healthcheck. The combined healthcheck requires both
`http://127.0.0.1:18753/health` and `http://127.0.0.1:52625/v1/systemone/models`; CIRU has
five minutes to load.

Pull the judge once (the same `inkling-d3-cache` volume as the sibling):

```sh
./pull_combined.sh
```

Run:

```sh
INKLING_NETWORK=inkling-net ./serve_combined.sh
```

`serve_combined.sh` publishes `8081:18753` (CIRU) and `52625:52625` (D3). It mounts
`~/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151`, `~/models/Inkling-2-Mini-DFlash2`, the
`inkling-cache` CIRU cache, and `inkling-d3-cache`; override with `INKLING_MODEL_DIR`,
`INKLING_DFLASH2_DIR`, `INKLING_D3_CACHE`, and `INKLING_COMBINED_IMAGE`. It requires
`/dev/kfd`, `/dev/dri`, `/dev/accel/accel0`, and unlimited memlock.

The supervisor starts D3 first, waits for `/v1/systemone/models`, then starts CIRU; starting
both at once stalls D3 at its NPU memory reservation. After that it exits the container if
either server exits. A missing NPU, model cache, or CIRU weight fails the whole container
rather than leaving a half-running service. Use the sibling image if CIRU must stay up
without the judge. Do not run the combined container alongside `serve_inkling.sh`,
`serve_d3.sh`, or a host D3 service: ports 8081/52625 and the devices are shared. The
default `Containerfile` and `serve_inkling.sh` remain unchanged.

The omp wiring above is unchanged: CIRU at `http://HOST:8081/v1`, judge provider
`npu-d3/d3:lite` at `http://HOST:52625`. The combined entrypoint supervises both processes;
a systemd unit can call `serve_combined.sh` directly (the sibling `ciru-d3.service` does
not apply).

## Optional systemd user unit (sibling image)

```sh
cp serve_d3.sh wait_d3.sh ciru-d3.service ~/
chmod +x ~/serve_d3.sh ~/wait_d3.sh
mkdir -p ~/.config/systemd/user
cp ~/ciru-d3.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now ciru-d3.service
```

The unit uses `%h/serve_d3.sh` and `%h/wait_d3.sh`. It inherits the script default network
(`podman`); for an internal network, add `Environment=INKLING_NETWORK=inkling-net` with
`systemctl --user edit ciru-d3.service`, or edit `~/serve_d3.sh`. Enable linger if this box
must start it without a login session. The unit gates activation on
`/v1/systemone/models` through `wait_d3.sh`.

A **systemd user unit** inherits the user manager's hard memlock limit. If the unit fails
with `mmap ... Resource temporarily unavailable` or `EAGAIN`, `--ulimit memlock=-1:-1`
cannot exceed that hard limit. Raise it in `/etc/systemd/user.conf`:

```ini
[Manager]
DefaultLimitMEMLOCK=infinity
```

then run `systemctl --user daemon-reexec` and log out/in (or use a system-level unit). A
user unit that only sets `LimitMEMLOCK=infinity` is not enough on hosts whose manager hard
limit is 8 MiB.

## omp wiring (client)

Merge `omp-models.strix-npu-judge.yml` under the top-level `providers:` key of
`~/.omp/agent/models.yml`, replacing `HOST`. Then add the judge role while preserving your
existing roles:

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

- The System One endpoint has no authentication. Publish it on a trusted LAN only, or keep
  it loopback and use the SSH tunnel.
- The decision model is downloaded at runtime, not baked into the image. Check the model's
  license before redistribution.
- `d3:lite` is a routing-grade decision model, not TypeSafe Jev. Its level choices should
  be calibrated against your workload before trusting `auto`; the judge is ~0.1 s, the
  selected chat effort dominates turn time.
