# Combined CIRU + D3 Lite image and omp judge

This repo builds exactly two images:

- **pure CIRU** from `Containerfile` — the GPU/vLLM server, no NPU code;
- **combined CIRU + D3 Lite** from `Containerfile.combined` — the released CIRU image plus
  bundled XRT/FastFlowLM and a fail-fast supervisor.

The combined image is the only D3 form in the repo. It needs `/dev/accel/accel0` in addition
to the GPU devices, publishes CIRU on `8081` and D3 on `52625`, and runs both servers in one
container. The default pure image and `serve_inkling.sh` are unchanged.

## Requirements

- AMD Strix Halo with working GPU `/dev/kfd` and `/dev/dri`; the combined image also needs the
  XDNA2 NPU with kernel 7.0+, `amdxdna`, firmware 1.1+, and `/dev/accel/accel0`.
- Podman; rootless is fine. The combined launcher passes `--ulimit memlock=-1:-1`; the
  user/session must allow unlimited locked memory (or run rootful podman).
- `curl` on the host for `wait_combined.sh`.
- The CIRU weights and DFlash 2 drafter (see the README).
- Network only for the one-time `d3:lite` model pull; serving needs no egress.

Check the NPU / memlock before starting:

```sh
ls -l /dev/accel/accel0
ulimit -l                     # should be unlimited
```

## Build

Build the pure image first, then the combined image from it:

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
podman run --rm --entrypoint /usr/bin/flm \
  --device /dev/accel/accel0 --ulimit memlock=-1:-1 \
  localhost/ciru-inkling:1.7.0-d3 validate
```

Expected output includes `/dev/accel/accel0`, the firmware version, `amdxdna`, and
`Memlock Limit: infinity`.

## Pull the decision model once

```sh
./pull_combined.sh
```

This stores `d3:lite` in the `inkling-d3-cache` volume and needs egress. If serving on an
internal network, leave the pull on the default (`podman`) network, then serve on the
internal network.

## Run

```sh
INKLING_NETWORK=inkling-net ./serve_combined.sh
```

The container publishes:

- CIRU: `http://HOST:8081/v1` (`/health`, model `main`)
- D3: `http://HOST:52625/v1/systemone` (model `d3:lite`)

`serve_combined.sh` mounts `~/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151`,
`~/models/Inkling-2-Mini-DFlash2`, the `inkling-cache` CIRU cache, and
`inkling-d3-cache`; override with `INKLING_MODEL_DIR`, `INKLING_DFLASH2_DIR`,
`INKLING_D3_CACHE`, and `INKLING_COMBINED_IMAGE`.

The entrypoint starts D3 first, waits for `/v1/systemone/models`, then starts CIRU; starting
both at once stalls D3 at its NPU memory reservation. It exits the container if either server
exits. A missing NPU, model cache, or CIRU weight fails the whole container rather than
leaving a half-running service. Do not run it alongside `serve_inkling.sh` or a host-native
D3 service: ports 8081/52625 and the devices are shared. Use the pure image if CIRU must stay
up without the judge.

Smoke test both endpoints:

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

The combined container needs both devices, the user's rootless podman storage, and unlimited
memlock. A system-level unit running as the podman user avoids the user manager's 8 MiB hard
memlock limit:

```ini
[Unit]
Description=Inkling-2-Mini CIRU + D3 Lite (combined podman)
After=network-online.target user@UID.service
Wants=network-online.target

[Service]
Type=exec
User=USER
Group=USER
Environment=HOME=USER_HOME
Environment=XDG_RUNTIME_DIR=/run/user/UID
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/UID/bus
Environment=INKLING_NETWORK=inkling-net
ExecStart=USER_HOME/serve_combined.sh
ExecStartPost=USER_HOME/wait_combined.sh
Restart=on-failure
RestartSec=15
TimeoutStartSec=420
TimeoutStopSec=60
LimitMEMLOCK=infinity
Delegate=yes

[Install]
WantedBy=multi-user.target
```

Copy `serve_combined.sh` and `wait_combined.sh` to `USER_HOME`, make them executable, install
the unit, then:

```sh
sudo systemctl daemon-reload
sudo systemctl enable --now inkling-combined.service
sudo systemctl status inkling-combined.service --no-pager
journalctl -u inkling-combined.service -n 50 --no-pager
```

Replace `USER_HOME` with the podman user's home and `UID` with the numeric UID. The unit
starts after the user manager so `/run/user/UID` and the rootless podman runtime exist;
`LimitMEMLOCK=infinity` is on the system service, not the user manager. If using a user unit
instead, the user manager hard memlock applies: set `DefaultLimitMEMLOCK=infinity` in
`/etc/systemd/user.conf`, run `systemctl --user daemon-reexec`, and re-login, or keep the
system-level unit.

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
