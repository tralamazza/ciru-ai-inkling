#!/bin/bash

# Read-only host preflight for the combined CIRU + D3 Lite server. No sudo, no
# writes: it only reports what a newcomer machine is missing. One PASS/FAIL/WARN
# line per check, then a summary; exit 1 if any check FAILs.
set -u

MODEL_DIR=${INKLING_MODEL_DIR:-$HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151}
DFLASH2_DIR=${INKLING_DFLASH2_DIR:-$HOME/models/Inkling-2-Mini-DFlash2}
NETWORK=${INKLING_NETWORK:-inkling-net}
IMAGE=${INKLING_COMBINED_IMAGE:-localhost/ciru-inkling:1.7.0-d3}
MIN_FREE_KIB=$((70 * 1024 * 1024))

fails=0
warns=0
passes=0

pass() { printf 'PASS  %s\n' "$*"; passes=$((passes + 1)); }
fail() { printf 'FAIL  %s\n' "$*"; fails=$((fails + 1)); }
warn() { printf 'WARN  %s\n' "$*"; warns=$((warns + 1)); }

# Nearest existing ancestor, so a missing model directory is not reported as a
# missing filesystem.
df_target() {
  p=$1
  while [ ! -d "$p" ] && [ "$p" != "/" ]; do
    p=$(dirname "$p")
  done
  printf '%s' "$p"
}

check_space() {
  label=$1
  path=$(df_target "$2")
  avail=$(df -Pk "$path" 2>/dev/null | awk 'NR == 2 { print $4 }')
  if [ -z "${avail:-}" ]; then
    fail "disk for ${label}: cannot read free space at ${path}"
  elif [ "$avail" -lt "$MIN_FREE_KIB" ]; then
    fail "disk for ${label}: $((avail / 1024 / 1024)) GiB free at ${path}, need 70 GiB (image + 24 GB checkpoint + drafter + d3 cache)"
  else
    pass "disk for ${label}: $((avail / 1024 / 1024)) GiB free at ${path}"
  fi
}

echo "preflight: $(hostname) ($(uname -m), kernel $(uname -r))"
echo "preflight: image ${IMAGE}, network ${NETWORK}"

# --- platform -----------------------------------------------------------------
if [ "$(uname -m)" = x86_64 ]; then
  pass "architecture x86_64"
else
  fail "architecture $(uname -m); needs x86_64 (Strix Halo x86_64 host)"
fi

if command -v podman >/dev/null 2>&1; then
  pmaj=$(podman --version | awk '{ print $3 }' | cut -d. -f1)
  case "${pmaj:-}" in
    '' | *[!0-9]*) fail "podman version unreadable: $(podman --version)" ;;
    *)
      if [ "$pmaj" -ge 5 ]; then
        pass "podman $(podman --version | awk '{ print $3 }')"
      else
        fail "podman $(podman --version | awk '{ print $3 }'); needs >= 5"
      fi
      ;;
  esac
else
  fail "podman not found; install podman >= 5"
fi

if command -v curl >/dev/null 2>&1; then
  pass "curl present"
else
  fail "curl not found; needed for wait_combined.sh and make status"
fi

krel=$(uname -r)
kmm=${krel%%-*}
kmajor=${kmm%%.*}
case "$kmajor" in
  '' | *[!0-9]*) fail "kernel ${krel}: cannot parse the major version; kernel 7.0+ with amdxdna required" ;;
  *)
    if [ "$kmajor" -ge 7 ]; then
      pass "kernel ${krel}"
    else
      fail "kernel ${krel}; kernel 7.0+ with amdxdna required"
    fi
    ;;
esac

# --- devices and permissions ---------------------------------------------------
dev_missing=
for d in /dev/kfd /dev/dri/renderD128 /dev/accel/accel0; do
  [ -e "$d" ] || dev_missing="${dev_missing} ${d}"
done
if [ -z "$dev_missing" ]; then
  pass "devices /dev/kfd /dev/dri/renderD128 /dev/accel/accel0"
else
  fail "missing device(s):${dev_missing}; GPU needs amdgpu/ROCm, NPU needs amdxdna"
fi

if [ -d /sys/module/amdxdna ]; then
  pass "amdxdna loaded"
else
  fail "/sys/module/amdxdna missing; NPU needs the amdxdna driver and firmware 1.1+"
fi

# Access, not group membership: distros grant the nodes differently (render
# group, ACLs, 0666), and podman needs to open them for --device to work.
denied=
checked=0
for d in /dev/kfd /dev/dri/renderD128 /dev/accel/accel0; do
  [ -e "$d" ] || continue
  checked=$((checked + 1))
  if [ ! -r "$d" ] || [ ! -w "$d" ]; then
    denied="${denied} ${d}"
  fi
done
if [ "$checked" -eq 0 ]; then
  : # absence is already reported above
elif [ -z "$denied" ]; then
  pass "read/write access to the GPU and NPU device nodes"
else
  dev_group=$(stat -c '%G' /dev/dri/renderD128 2>/dev/null || echo render)
  fail "no read/write access to:${denied}; sudo usermod -aG ${dev_group} $(id -un) then re-login"
fi

# --- resource limits -----------------------------------------------------------
if [ "$(ulimit -l)" = unlimited ]; then
  pass "memlock unlimited"
else
  fail "memlock limit is $(ulimit -l), needs unlimited; run these two commands, then re-login:
      echo '* soft memlock unlimited' | sudo tee /etc/security/limits.d/99-npu.conf
      echo '* hard memlock unlimited' | sudo tee -a /etc/security/limits.d/99-npu.conf"
fi

# --- podman configuration ------------------------------------------------------
rootless=$(podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null || true)
if [ "${rootless:-}" = true ]; then
  pass "podman rootless"
else
  fail "podman is not rootless (reported '${rootless:-unknown}'); the launchers assume rootless podman"
fi

graphroot=$(podman info --format '{{.Store.GraphRoot}}' 2>/dev/null || true)
if [ -n "${graphroot:-}" ]; then
  check_space "podman graph root" "$graphroot"
else
  fail "cannot read the podman graph root; is podman working? (podman info)"
fi
check_space "models" "$(dirname "$MODEL_DIR")"

# --- running instance and ports ------------------------------------------------
running=0
if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet inkling-combined 2>/dev/null; then
  running=1
fi
if podman container exists inkling-combined 2>/dev/null; then
  running=1
fi

if [ "$running" -eq 1 ]; then
  fail "combined already running; use make status / make logs / make down (quickstart will not replace a live server)"
elif command -v ss >/dev/null 2>&1; then
  busy=$(ss -ltnH 2>/dev/null | awk '{ print $4 }' | grep -E ':(8081|52625)$' || true)
  if [ -z "$busy" ]; then
    pass "ports 8081 and 52625 free"
  else
    fail "ports in use: $(printf '%s' "$busy" | tr '\n' ' '); stop the other CIRU/D3 server"
  fi
else
  fail "ss not found; cannot check ports 8081 and 52625 (install iproute2)"
fi

# --- created by quickstart, or needed now --------------------------------------
if podman network exists "$NETWORK" 2>/dev/null; then
  pass "podman network ${NETWORK}"
else
  warn "podman network ${NETWORK} does not exist; make quickstart creates it, or run make network now"
fi

for d in "$MODEL_DIR" "$DFLASH2_DIR"; do
  if [ -d "$d" ]; then
    pass "model directory ${d}"
  else
    warn "model directory ${d} missing; make quickstart downloads it"
  fi
done

if podman image exists "$IMAGE" 2>/dev/null; then
  pass "image ${IMAGE}"
else
  warn "image ${IMAGE} absent; make quickstart pulls it (make quickstart-build builds it)"
fi

# --- summary -------------------------------------------------------------------
echo
if [ "$fails" -eq 0 ]; then
  printf 'preflight: %d check(s) passed, %d warning(s)\n' "$passes" "$warns"
  printf 'preflight: ready\n'
  exit 0
fi
printf 'preflight: %d passed, %d failure(s), %d warning(s)\n' "$passes" "$fails" "$warns"
printf 'preflight: fix the FAIL lines above, then re-run make doctor\n'
exit 1
