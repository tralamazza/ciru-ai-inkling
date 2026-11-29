#!/bin/sh

# Both endpoints plus the container line. HOST below is a literal placeholder:
# replace it with the address your client uses.
set -u

fail=0

if curl -fsS --max-time 5 http://127.0.0.1:8081/health >/dev/null 2>&1; then
  echo "CIRU health OK"
else
  echo "CIRU health FAIL"
  fail=1
fi

if curl -fsS --max-time 5 http://127.0.0.1:52625/v1/systemone/models >/dev/null 2>&1; then
  echo "D3 models OK"
else
  echo "D3 models FAIL"
  fail=1
fi

podman ps --filter name=inkling-combined --format '{{.Names}} {{.Status}} {{.Ports}}'

printf 'CIRU  http://HOST:8081/v1  (model main)\n'
printf 'D3    http://HOST:52625/v1/systemone  (model d3:lite)\n'

exit "$fail"
