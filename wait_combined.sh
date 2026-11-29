#!/bin/sh

# ExecStartPost gate for the combined systemd unit: both CIRU and D3 must
# answer. 360 s worst case; the CIRU load dominates.
i=0
while [ "$i" -lt 180 ]; do
  if curl -sf --max-time 2 http://127.0.0.1:8081/health >/dev/null 2>&1 && \
     curl -sf --max-time 2 http://127.0.0.1:52625/v1/systemone/models >/dev/null 2>&1; then
    exit 0
  fi
  i=$((i + 1))
  sleep 2
done
echo "combined: endpoints not ready within 360 s" >&2
exit 1
