#!/usr/bin/env bash
# Combined CIRU + D3 Lite entrypoint. Starts D3 first and waits for its
# System One endpoint before starting CIRU: concurrent GPU/NPU initialization
# stalls D3 at its memory reservation. Once D3 is ready, both run together;
# if either exits, the container exits. CIRU arguments come from the image CMD
# (or the extra args passed to `podman run`).
set -u

d3_decision="${INKLING_D3_DECISION:-d3:lite}"
d3_port="${INKLING_D3_PORT:-52625}"

log() { printf 'combined: %s\n' "$*" >&2; }

d3_pid=
ciru_pid=
stop_children() {
  trap - TERM INT EXIT
  log "stopping CIRU (${ciru_pid:-not started}) and D3 (${d3_pid})"
  if [ -n "$ciru_pid" ]; then
    kill -TERM "$ciru_pid" 2>/dev/null || true
  fi
  kill -TERM "$d3_pid" 2>/dev/null || true
  if [ -n "$ciru_pid" ]; then
    wait "$ciru_pid" 2>/dev/null || true
  fi
  wait "$d3_pid" 2>/dev/null || true
}
trap stop_children TERM INT EXIT

log "starting D3 ${d3_decision} on 0.0.0.0:${d3_port}"
/usr/bin/flm serve --decision "$d3_decision" --host 0.0.0.0 --port "$d3_port" &
d3_pid=$!

log "waiting for D3 readiness"
i=0
d3_ready=0
while [ "$i" -lt 60 ]; do
  if curl -sf --max-time 2 "http://127.0.0.1:${d3_port}/v1/systemone/models" >/dev/null 2>&1; then
    d3_ready=1
    break
  fi
  if ! kill -0 "$d3_pid" 2>/dev/null; then
    log "D3 exited before becoming ready"
    wait "$d3_pid"
    exit $?
  fi
  i=$((i + 1))
  sleep 1
done
if [ "$d3_ready" -ne 1 ]; then
  log "D3 did not become ready"
  exit 1
fi
log "D3 ready; starting CIRU"

/opt/ciru/serve.sh "$@" &
ciru_pid=$!

set +e
wait -n "$ciru_pid" "$d3_pid"
status=$?
log "a server exited (status ${status}); stopping the container"
exit "$status"
