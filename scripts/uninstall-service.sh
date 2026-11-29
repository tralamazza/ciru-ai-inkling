#!/bin/bash

# Remove the unit only: images, models, caches, and the container stay. Linger
# is left enabled.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "uninstall-service: must run as root; use make uninstall-service" >&2
  exit 1
fi

UNIT=/etc/systemd/system/inkling-combined.service

if [ -f "$UNIT" ]; then
  systemctl stop inkling-combined.service 2>/dev/null || true
  systemctl disable inkling-combined.service 2>/dev/null || true
  rm -f "$UNIT"
  systemctl daemon-reload
  systemctl reset-failed inkling-combined.service 2>/dev/null || true
  echo "uninstall-service: removed ${UNIT}"
else
  echo "uninstall-service: ${UNIT} not installed"
fi

echo "uninstall-service: images, models, caches, and the container were left in place"
