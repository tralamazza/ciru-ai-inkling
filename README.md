# ciru-ai-inkling

Run [Inkling 2 Mini CIRU Halo Agent v1.7.0](https://github.com/ciru-ai/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151)
on an AMD Ryzen AI Max+ ("Strix Halo") box in one Podman container. CIRU answers on port `8081`;
the FastFlowLM `d3:lite` judge answers on the NPU at `52625`.

## Requirements

- Strix Halo GPU: `/dev/kfd`, `/dev/dri/renderD128`
- XDNA2 NPU: kernel 7.0 or newer, `amdxdna`, firmware 1.1 or newer, `/dev/accel/accel0`
- Rootless Podman 5 or newer, and `curl`
- `ulimit -l` unlimited, and read/write access to `/dev/kfd`, `/dev/dri/renderD128`, and
  `/dev/accel/accel0` (the `render` group on most distros)
- About 70 GiB free disk, plus internet for the first run

`make doctor` checks all of it, read-only, and prints the fix for every failure.

## Run it

```sh
git clone https://github.com/tralamazza/ciru-ai-inkling.git
cd ciru-ai-inkling
make quickstart
```

That runs the steps below, in order, and stops at the first failure:

| Step | What it does |
|---|---|
| `make doctor` | checks the host |
| `make network` | creates the internal bridge |
| `make image` | pulls the prebuilt combined image (21.4 GB) |
| `make npu-check` | validates the NPU inside that image |
| `make models` | downloads the CIRU weights (21 GB) and DFlash 2 drafter (0.9 GB) |
| `make d3` | pulls the `d3:lite` decision model, once |
| `make up` | starts the container in the foreground |

The first run downloads about 43 GB, plus the `d3:lite` model. Ctrl-C stops the container.

Then check both endpoints:

```sh
make status
curl http://HOST:8081/health
curl http://HOST:52625/v1/systemone/models
```

- CIRU: `http://HOST:8081/v1`, OpenAI-compatible, model `main`
- Judge: `http://HOST:52625/v1/systemone`, model `d3:lite`

## Keep it running

```sh
make install-service     # systemd unit, starts at boot
make status
make logs
make down
make uninstall-service   # removes the unit only; image and models stay
```

## If it fails

- Run `make doctor`; every FAIL line contains its own fix.
- `make image` fails, or you would rather not use the prebuilt image: `make quickstart-build`
  builds both images locally and then runs the same steps. Building costs about 15 minutes on a
  cold cache (nearly all of it the ROCm vLLM install in the pure image), against a 21.4 GB pull.
- Ports 8081 or 52625 busy, or "combined already running": `make down`.
- Nothing downloads: the first run needs egress. Serving itself joins an internal network.

## Manual / development

`Makefile` and `scripts/` drive everything. `Containerfile` builds the GPU-only image;
`Containerfile.combined` adds XRT plus FastFlowLM and the supervisor from
`combined-entrypoint.sh`, which starts the judge first, waits for it, then starts CIRU.

```sh
make build                                    # localhost/ciru-inkling:1.7.0 and :1.7.0-d3
NETWORK=inkling-net ./serve_inkling.sh        # GPU only, no judge, port 8081
./pull_combined.sh                            # one-time d3:lite pull, needs egress
NETWORK=inkling-net ./serve_combined.sh       # both servers, ports 8081 and 52625
make help                                     # every target and variable
```

The combined image needs `--format docker` to keep its `HEALTHCHECK` (the Makefile does this).
By hand:

```sh
podman build -t localhost/ciru-inkling:1.7.0 .
podman build --format docker -f Containerfile.combined --build-arg CIRU_TAG=1.7.0 \
  -t localhost/ciru-inkling:1.7.0-d3 .
```

The pure image serves model `main`, context 524288, KV budget 32768 MiB; override its `CMD` by
passing `--model /models/inkling ...` after the tag. Do not run the pure and combined launchers
at once: ports and devices are shared. `make publish` is maintainer-only, for the GHCR push.

Judge internals, the systemd unit, and the omp client wiring: [npu-d3-judge.md](npu-d3-judge.md).

## Upgrade

Bump the `git clone --branch` tag in `Containerfile`, then `make build`. v1.7.0 also replaces the
`optimized-weights/final-layers/layer20-23-c1` files and drops the `optimized-weights/experts`
bank; delete or rename that directory if it exists, because `serve.sh` still enables it. Re-fetch
the changed files from the
[Hugging Face bundle](https://huggingface.co/jcbtc/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151).

## Third-party licenses and attribution

Every license text ships inside the image; `/opt/ciru/notices/NOTICE` indexes them. That includes
the closed-source FastFlowLM NPU binaries (redistributable unmodified with their license), XRT,
vLLM, torch, and the AMD ROCm MIT text the wheels omit. Weights and `d3:lite` are downloaded at
runtime and are not redistributed here.

This repository is unofficial and not affiliated with or endorsed by AMD. `AMD`, `Ryzen AI`,
`FastFlowLM`, `Inkling`, and `CIRU` are names of their respective owners.
