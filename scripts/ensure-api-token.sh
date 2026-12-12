#!/bin/bash
# ensure-api-token.sh
# Make sure an env file (mode 0600) holds a non-empty bearer token, generated
# on this host when there is none. The token is never printed, logged or
# passed on a command line; only the file name and what happened are said.
#
# Usage:
#   sudo ./scripts/ensure-api-token.sh --env-file /etc/cloud-phone/control-api.env
#   sudo ./scripts/ensure-api-token.sh --env-file /etc/cloud-phone/orchestrator.env --var ORCH_API_TOKEN
#   sudo ./scripts/ensure-api-token.sh --env-file F --migrate-from /etc/default/redroid-cloud-phone
#
# --migrate-from FILE: when the env file has no token but FILE does (an older
# install kept API_TOKEN there), that token is copied, so a live phone's token
# is not rotated by a re-install. Callers (OSLO's CLOUD_PHONE_API_TOKEN, the
# orchestrator's ORCH_CONTROL_API_TOKEN) keep working.

set -euo pipefail

ENV_FILE=""
VAR="API_TOKEN"
MIGRATE_FROM=""
OWNER=""
DRY_RUN="false"

usage() {
    sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
    cat <<'EOF'
Options:
  --env-file PATH      the env file to hold the token (created 0600)
  --var NAME           variable name (default API_TOKEN)
  --migrate-from PATH  take an existing token from this file instead of generating one
  --owner USER:GROUP   chown the env file (e.g. root:cloudphone)
  --dry-run            say what would happen; write nothing
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --env-file) ENV_FILE="${2:-}"; shift 2 ;;
        --var) VAR="${2:-}"; shift 2 ;;
        --migrate-from) MIGRATE_FROM="${2:-}"; shift 2 ;;
        --owner) OWNER="${2:-}"; shift 2 ;;
        --dry-run) DRY_RUN="true"; shift ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

[[ -n "$ENV_FILE" ]] || { echo "--env-file is required" >&2; exit 1; }
[[ "$VAR" =~ ^[A-Z_][A-Z0-9_]*$ ]] || { echo "--var must be an env variable name" >&2; exit 1; }

# The value of VAR in FILE (last assignment wins, quotes stripped), or "".
value_in() {
    local file="$1"
    [[ -r "$file" ]] || { echo ""; return 0; }
    awk -v k="$VAR" '
        { line = $0; sub(/^[ \t]*(export[ \t]+)?/, "", line) }
        index(line, k "=") == 1 { v = substr(line, length(k) + 2) }
        END {
            gsub(/^[ \t]+|[ \t]+$/, "", v)
            if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
            print v
        }' "$file"
}

generate() {
    # 32 random bytes as 64 hex characters, from the kernel's CSPRNG.
    head -c 32 /dev/urandom | od -An -v -tx1 | tr -d ' \n'
}

current="$(value_in "$ENV_FILE")"
if [[ -n "$current" ]]; then
    action="kept"
    value=""
else
    migrated=""
    [[ -n "$MIGRATE_FROM" ]] && migrated="$(value_in "$MIGRATE_FROM")"
    if [[ -n "$migrated" ]]; then
        action="migrated"
        value="$migrated"
    else
        action="generated"
        value="$(generate)"
    fi
fi

if [[ "$DRY_RUN" == "true" ]]; then
    case "$action" in
        kept) echo "$VAR: already set in $ENV_FILE; would be kept (not printed)" ;;
        migrated) echo "$VAR: would be migrated from $MIGRATE_FROM into $ENV_FILE (0600; not printed)" ;;
        *) echo "$VAR: would be generated into $ENV_FILE (0600; not printed)" ;;
    esac
    exit 0
fi

umask 077
mkdir -p "$(dirname "$ENV_FILE")"
if [[ "$action" != "kept" ]]; then
    tmp="$(mktemp "$(dirname "$ENV_FILE")/.$(basename "$ENV_FILE").XXXXXX")"
    trap 'rm -f "$tmp"' EXIT
    if [[ -f "$ENV_FILE" ]]; then
        # Every other line stays; empty assignments of VAR go.
        awk -v k="$VAR" '
            { line = $0; sub(/^[ \t]*(export[ \t]+)?/, "", line) }
            index(line, k "=") == 1 { next }
            { print }' "$ENV_FILE" > "$tmp"
    fi
    # printf is a builtin: the value is never on a command line.
    printf '%s=%s\n' "$VAR" "$value" >> "$tmp"
    chmod 600 "$tmp"
    mv -f "$tmp" "$ENV_FILE"
    trap - EXIT
fi
chmod 600 "$ENV_FILE"
if [[ -n "$OWNER" ]]; then
    chown "$OWNER" "$ENV_FILE"
fi

case "$action" in
    kept) echo "$VAR: already set in $ENV_FILE; kept (mode 0600, not printed)" ;;
    migrated) echo "$VAR: migrated from $MIGRATE_FROM into $ENV_FILE (mode 0600, not printed)" ;;
    *) echo "$VAR: generated into $ENV_FILE (mode 0600, not printed). Callers read it there with sudo; never paste it into chat." ;;
esac
