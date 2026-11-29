#!/bin/bash

# Install the system-level unit that runs the combined container as the podman
# user. Run as root via `make install-service` (sudo -E), which keeps the
# INKLING_* configuration.
set -eu

if [ "$(id -u)" -ne 0 ]; then
  echo "install-service: must run as root; use make install-service" >&2
  exit 1
fi

TARGET_USER="${SUDO_USER:-$(id -un)}"
if [ "$TARGET_USER" = root ]; then
  echo "install-service: refuses to install rootless podman as root; run make install-service as your podman user" >&2
  exit 1
fi

TARGET_UID="$(id -u "$TARGET_USER")"
TARGET_GROUP="$(id -gn "$TARGET_USER")"
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
REPO="$(cd "$(dirname "$0")/.." && pwd)"

NETWORK="${INKLING_NETWORK:-inkling-net}"
IMAGE="${INKLING_COMBINED_IMAGE:-localhost/ciru-inkling:1.7.0-d3}"
MODEL_DIR="${INKLING_MODEL_DIR:-$TARGET_HOME/models/Inkling-2-Mini-CIRU-Halo-Agent-gfx1151}"
DFLASH2_DIR="${INKLING_DFLASH2_DIR:-$TARGET_HOME/models/Inkling-2-Mini-DFlash2}"

UNIT=/etc/systemd/system/inkling-combined.service

as_user() {
  su -s /bin/sh "$TARGET_USER" -c "$1"
}

if [ -z "$TARGET_HOME" ] || [ "$TARGET_HOME" = / ]; then
  echo "install-service: cannot resolve the home directory of ${TARGET_USER}" >&2
  exit 1
fi

# The service runs as TARGET_USER, so that user has to read the repo scripts.
for f in "$REPO" "$REPO/serve_combined.sh" "$REPO/wait_combined.sh"; do
  if ! as_user "test -r '$f'"; then
    echo "install-service: ${f} is not readable by ${TARGET_USER}" >&2
    exit 1
  fi
done
for f in serve_combined.sh wait_combined.sh; do
  if ! as_user "test -x '$REPO/$f'"; then
    echo "install-service: ${REPO}/${f} is not executable by ${TARGET_USER}; chmod +x it" >&2
    exit 1
  fi
done

if as_user "XDG_RUNTIME_DIR=/run/user/${TARGET_UID} podman container exists inkling-combined" 2>/dev/null; then
  echo "install-service: container inkling-combined exists; run make down first" >&2
  exit 1
fi

if ! as_user "XDG_RUNTIME_DIR=/run/user/${TARGET_UID} podman image exists '$IMAGE'" 2>/dev/null; then
  echo "install-service: ${IMAGE} is not pulled for ${TARGET_USER}; the unit pulls it on first start" >&2
fi

was_active=0
if systemctl is-active --quiet inkling-combined.service 2>/dev/null; then
  was_active=1
fi

cat >"$UNIT" <<UNIT
[Unit]
Description=Inkling-2-Mini CIRU + D3 Lite (combined podman)
After=network-online.target user@${TARGET_UID}.service
Wants=network-online.target

[Service]
Type=exec
User=${TARGET_USER}
Group=${TARGET_GROUP}
Environment=HOME=${TARGET_HOME}
Environment=XDG_RUNTIME_DIR=/run/user/${TARGET_UID}
Environment=DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${TARGET_UID}/bus
Environment=INKLING_NETWORK=${NETWORK}
Environment=INKLING_COMBINED_IMAGE=${IMAGE}
Environment=INKLING_MODEL_DIR=${MODEL_DIR}
Environment=INKLING_DFLASH2_DIR=${DFLASH2_DIR}
ExecStart=${REPO}/serve_combined.sh
ExecStartPost=${REPO}/wait_combined.sh
Restart=on-failure
RestartSec=15
TimeoutStartSec=420
TimeoutStopSec=60
LimitMEMLOCK=infinity
Delegate=yes

[Install]
WantedBy=multi-user.target
UNIT

chmod 644 "$UNIT"
systemctl daemon-reload

if ! loginctl enable-linger "$TARGET_USER"; then
  echo "install-service: loginctl enable-linger failed; the unit still starts while ${TARGET_USER} is logged in" >&2
fi

echo "install-service: ${UNIT} (user ${TARGET_USER}, network ${NETWORK}, image ${IMAGE})"
if [ "$was_active" -eq 1 ]; then
  echo "install-service: unit was active; restarting"
  systemctl restart inkling-combined.service
else
  systemctl enable --now inkling-combined.service
fi

systemctl status --no-pager inkling-combined.service || true

echo
rc=0
check() {
  if curl -fsS --max-time 10 "$1" >/dev/null 2>&1; then
    echo "OK   $1"
  else
    echo "FAIL $1"
    rc=1
  fi
}
check http://127.0.0.1:8081/health
check http://127.0.0.1:52625/v1/systemone/models
exit "$rc"
