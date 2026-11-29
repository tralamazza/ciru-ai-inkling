#!/bin/sh

# ExecStartPost gate for ciru-d3.service: fail activation if the decision
# endpoint never answers. 180 s worst case.
i=0
while [ "$i" -lt 90 ]; do
  if curl -sf --max-time 2 http://127.0.0.1:52625/v1/systemone/models >/dev/null 2>&1; then
    exit 0
  fi
  i=$((i + 1))
  sleep 2
done
exit 1
