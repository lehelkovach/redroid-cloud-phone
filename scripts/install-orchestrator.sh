#!/bin/bash
# install-orchestrator.sh
# Install the phone orchestrator (orchestrator/server.py, :8090) as the
# systemd unit cloud-phone-orchestrator.service, with persistent state.
#
#   sudo ./scripts/install-orchestrator.sh [--with-oci] [--enable]
#   ./scripts/install-orchestrator.sh --dry-run
#
# What it does:
#   - a system user `cloudphone` (no login shell, no home);
#   - this checkout's orchestrator/ copied to /opt/redroid-cloud-phone, with a
#     venv there (orchestrator/requirements.txt; --with-oci adds the OCI SDK
#     for ORCH_PHONE_PROVIDER=oci and hibernation);
#   - /etc/cloud-phone/orchestrator.env (0600) from the template when absent,
#     with ORCH_API_TOKEN generated on this host (never printed);
#   - /etc/cloud-phone/hibernate.env (0600) from the template when absent:
#     empty allowlist = hibernation off;
#   - state in /var/lib/cloud-phone-orchestrator (the unit's StateDirectory,
#     ORCH_STATE_DB), so a restart remembers leases, phones and hosts;
#   - the unit installed and daemon-reloaded. It is enabled and started only
#     with --enable.
#
# OCI auth on this box is its instance principal only; nothing here writes
# a user API key or an OCI CLI config file.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

DEST="/opt/redroid-cloud-phone"
ETC="/etc/cloud-phone"
ORCH_ENV="$ETC/orchestrator.env"
HIB_ENV="$ETC/hibernate.env"
STATE_DIR="/var/lib/cloud-phone-orchestrator"
SVC_USER="cloudphone"
UNIT="cloud-phone-orchestrator.service"
WITH_OCI="false"
ENABLE="false"
DRY_RUN="false"

usage() { sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --with-oci) WITH_OCI="true"; shift ;;
        --enable) ENABLE="true"; shift ;;
        --dry-run) DRY_RUN="true"; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

if [[ "$DRY_RUN" == "true" ]]; then
    echo "Dry run: cloud-phone orchestrator install"
    echo "  user: $SVC_USER (system, nologin)"
    echo "  code: $PROJECT_ROOT/orchestrator -> $DEST/orchestrator, venv $DEST/venv (oci sdk: $WITH_OCI)"
    echo "  env: $ORCH_ENV (0600, from config/orchestrator.env.example if absent; ORCH_API_TOKEN generated on the host, never printed)"
    echo "  hibernate: $HIB_ENV (0600, from config/hibernate.env.example if absent; empty allowlist = off)"
    echo "  state: $STATE_DIR (ORCH_STATE_DB=$STATE_DIR/state.sqlite3)"
    echo "  unit: /etc/systemd/system/$UNIT"
    echo "  oci auth: instance principal only (ORCH_HIBERNATE_OCI_AUTH=instance_principal)"
    echo "  enable: $([[ "$ENABLE" == "true" ]] && echo yes || echo no)"
    exit 0
fi

if [[ $EUID -ne 0 ]]; then
    echo "Run as root (sudo)." >&2
    exit 1
fi

echo "[1/6] Service user $SVC_USER"
if ! id -u "$SVC_USER" >/dev/null 2>&1; then
    useradd --system --no-create-home --shell /usr/sbin/nologin "$SVC_USER"
fi

echo "[2/6] Code and venv in $DEST"
mkdir -p "$DEST/orchestrator" "$DEST/scripts/lib" "$DEST/docker"
cp -r "$PROJECT_ROOT/orchestrator/." "$DEST/orchestrator/"
cp -r "$PROJECT_ROOT/docker/." "$DEST/docker/"
cp "$PROJECT_ROOT/scripts/"*.sh "$DEST/scripts/"
cp "$PROJECT_ROOT/scripts/lib/"*.sh "$DEST/scripts/lib/" 2>/dev/null || true
if [[ ! -x "$DEST/venv/bin/python" ]]; then
    python3 -m venv "$DEST/venv"
fi
"$DEST/venv/bin/pip" install --upgrade pip >/dev/null
"$DEST/venv/bin/pip" install -r "$DEST/orchestrator/requirements.txt" >/dev/null
if [[ "$WITH_OCI" == "true" ]]; then
    "$DEST/venv/bin/pip" install -r "$DEST/orchestrator/requirements-oci.txt" >/dev/null
fi

echo "[3/6] $ORCH_ENV"
install -d -m 0755 "$ETC"
if [[ ! -f "$ORCH_ENV" ]]; then
    install -m 0600 -o root -g root "$PROJECT_ROOT/config/orchestrator.env.example" "$ORCH_ENV"
fi
bash "$SCRIPT_DIR/ensure-api-token.sh" --env-file "$ORCH_ENV" --var ORCH_API_TOKEN

echo "[4/6] $HIB_ENV"
if [[ ! -f "$HIB_ENV" ]]; then
    install -m 0600 -o root -g root "$PROJECT_ROOT/config/hibernate.env.example" "$HIB_ENV"
    echo "  installed from config/hibernate.env.example (allowlist empty: hibernation off)"
else
    chmod 600 "$HIB_ENV"
    echo "  kept"
fi

echo "[5/6] State directory and unit"
install -d -m 0700 -o "$SVC_USER" -g "$SVC_USER" "$STATE_DIR"
install -m 0644 "$PROJECT_ROOT/systemd/$UNIT" "/etc/systemd/system/$UNIT"
systemctl daemon-reload

if [[ "$ENABLE" == "true" ]]; then
    echo "[6/6] Enable and start $UNIT"
    systemctl enable --now "$UNIT"
    sleep 2
    systemctl --no-pager --lines=5 status "$UNIT" || true
else
    echo "[6/6] Not enabled (pass --enable). To start it yourself:"
    echo "  sudo systemctl enable --now $UNIT"
fi

echo ""
echo "Check: curl -s http://127.0.0.1:8090/health   (open; /hosts needs Authorization: Bearer <ORCH_API_TOKEN from $ORCH_ENV>)"
echo "ORCH_CONTROL_API_TOKEN in $ORCH_ENV must equal the phones' API_TOKEN (/etc/cloud-phone/control-api.env on each phone host)."
