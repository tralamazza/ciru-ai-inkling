SHELL := /bin/bash

CIRU_TAG ?= 1.7.0
PUBLIC_COMBINED ?= ghcr.io/tralamazza/ciru-ai-inkling:$(CIRU_TAG)-d3
LOCAL_PURE ?= localhost/ciru-inkling:$(CIRU_TAG)
LOCAL_COMBINED ?= localhost/ciru-inkling:$(CIRU_TAG)-d3
IMAGE_COMBINED ?= $(PUBLIC_COMBINED)
NETWORK ?= inkling-net
MODEL_DIR ?= $(HOME)/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151
DFLASH2_DIR ?= $(HOME)/models/Inkling-2-Mini-DFlash2

# Every script and the installed systemd unit read these, so one `make` command
# line configures the whole path.
export INKLING_COMBINED_IMAGE := $(IMAGE_COMBINED)
export INKLING_NETWORK := $(NETWORK)
export INKLING_MODEL_DIR := $(MODEL_DIR)
export INKLING_DFLASH2_DIR := $(DFLASH2_DIR)
export LOCAL_COMBINED
export PUBLIC_COMBINED

.DEFAULT_GOAL := help
.PHONY: help doctor network image npu-check models build-pure build-combined \
        build d3 up quickstart quickstart-build status logs down \
        install-service uninstall-service publish

help:
	@printf '%s\n' \
	  'Inkling-2-Mini CIRU + D3 Lite on Strix Halo' \
	  '' \
	  '  make quickstart        Prebuilt: pull the combined image, fetch models and d3:lite, run in the foreground' \
	  '  make quickstart-build  Source path: build both images locally, then the same steps' \
	  '' \
	  '  make doctor            Host preflight (read-only, repeatable)' \
	  '  make network           Create the internal podman network (idempotent)' \
	  '  make image             Pull the prebuilt combined image' \
	  '  make npu-check         Validate the NPU stack inside the combined image' \
	  '  make models            Download the CIRU checkpoint and the DFlash 2 drafter' \
	  '  make build             Build the pure and combined images locally' \
	  '  make build-pure        Build only the pure CIRU image' \
	  '  make build-combined    Build only the combined image' \
	  '  make d3                Pull the d3:lite decision model (needs egress)' \
	  '  make up                Run the combined container in the foreground' \
	  '  make status            Check both endpoints and show the container' \
	  '  make logs              Follow the combined container logs' \
	  '  make down              Stop the combined service or container' \
	  '  make install-service   Install and enable the systemd unit (sudo)' \
	  '  make uninstall-service Stop, disable, and remove the unit (sudo)' \
	  '  make publish           Maintainer: push the combined image to GHCR' \
	  '' \
	  'Variables: CIRU_TAG, IMAGE_COMBINED, NETWORK, MODEL_DIR, DFLASH2_DIR, PUBLIC_COMBINED, LOCAL_PURE, LOCAL_COMBINED'

doctor:
	./scripts/preflight.sh

network:
	./scripts/ensure-network.sh

image:
	podman pull "$(PUBLIC_COMBINED)" || { \
	  echo "image: $(PUBLIC_COMBINED) is unavailable; use make quickstart-build (builds it locally)" >&2; \
	  exit 1; \
	}

npu-check:
	podman run --rm --entrypoint /usr/bin/flm \
	  --device /dev/accel/accel0 --ulimit memlock=-1:-1 \
	  "$(IMAGE_COMBINED)" validate

models:
	./scripts/fetch-models.sh

build-pure:
	podman build -t "$(LOCAL_PURE)" .

build-combined: build-pure
	podman build --format docker -f Containerfile.combined \
	  --build-arg CIRU_TAG="$(CIRU_TAG)" -t "$(LOCAL_COMBINED)" .

build: build-pure build-combined

d3:
	./pull_combined.sh

up:
	@if systemctl is-active --quiet inkling-combined 2>/dev/null; then \
	  echo "combined service is active; run make down or sudo systemctl stop inkling-combined" >&2; \
	  exit 1; \
	fi; \
	if podman container exists inkling-combined 2>/dev/null; then \
	  echo "combined container exists; run make down" >&2; \
	  exit 1; \
	fi
	./serve_combined.sh

# Prebuilt path: the public combined image. Blocks in the foreground so the
# newcomer sees the load and Ctrl-C stops it.
quickstart: doctor network image npu-check models d3 up

# No-registry path: build both images, then run the same steps against the
# local combined tag.
quickstart-build: doctor network build
	$(MAKE) IMAGE_COMBINED="$(LOCAL_COMBINED)" models d3 up

status:
	./scripts/status.sh

logs:
	podman logs -f inkling-combined

down:
	@if systemctl is-active --quiet inkling-combined 2>/dev/null; then \
	  sudo systemctl stop inkling-combined; \
	elif podman container exists inkling-combined 2>/dev/null; then \
	  podman stop -t 30 inkling-combined; \
	else \
	  echo "nothing running"; \
	fi

install-service:
	sudo -E ./scripts/install-service.sh

uninstall-service:
	sudo -E ./scripts/uninstall-service.sh

publish:
	./scripts/publish-image.sh
