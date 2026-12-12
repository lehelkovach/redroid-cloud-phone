#!/bin/bash
# verify-redroid-phone.sh
# Check Control API + optional GApps packages on a Redroid automation host.
#
# Usage:
#   ./scripts/verify-redroid-phone.sh --vm <IP> [--token-file FILE] [--require-gapps]
#   sudo ./scripts/verify-redroid-phone.sh --local
#
# The token (API_TOKEN) is taken from, in order: --token-file, $API_TOKEN,
# $CONTROL_API_ENV_FILE (default /etc/cloud-phone/control-api.env, readable
# with sudo on the phone host). It is sent as `Authorization: Bearer` through
# a header file on stdin, never on a command line, and never printed.

set -euo pipefail

VM=""
LOCAL="false"
PORT="${API_PORT:-8080}"
REQUIRE_GAPPS="${REQUIRE_GAPPS:-false}"
TOKEN_FILE=""
ENV_FILE="${CONTROL_API_ENV_FILE:-/etc/cloud-phone/control-api.env}"

usage() {
    cat <<'EOF'
Usage:
  ./scripts/verify-redroid-phone.sh --vm <IP> [--token-file FILE] [--require-gapps]
  ./scripts/verify-redroid-phone.sh --local [--require-gapps]

Token: --token-file (an env file with API_TOKEN=, or a bare token), else
$API_TOKEN, else $CONTROL_API_ENV_FILE (default /etc/cloud-phone/control-api.env).
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --vm) VM="${2:-}"; shift 2 ;;
        --local) LOCAL="true"; shift ;;
        --require-gapps) REQUIRE_GAPPS="true"; shift ;;
        --token-file) TOKEN_FILE="${2:-}"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
    esac
done

if [[ "$LOCAL" == "true" ]]; then
    BASE="http://127.0.0.1:${PORT}"
else
    [[ -n "$VM" ]] || { usage; exit 1; }
    BASE="http://${VM}:${PORT}"
fi

# API_TOKEN from an env file (last assignment, quotes stripped), or the
# file's only line when it is a bare token.
token_from_file() {
    local f="$1"
    [[ -r "$f" ]] || return 0
    awk '
        { line = $0; sub(/^[ \t]*(export[ \t]+)?/, "", line) }
        index(line, "API_TOKEN=") == 1 { v = substr(line, 11); found = 1 }
        NF && line !~ /=/ { bare = line; n++ }
        END {
            if (!found && n == 1) v = bare
            gsub(/^[ \t]+|[ \t]+$/, "", v)
            if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2)
            print v
        }' "$f"
}

TOKEN=""
SOURCE=""
if [[ -n "$TOKEN_FILE" ]]; then
    TOKEN="$(token_from_file "$TOKEN_FILE")"; SOURCE="--token-file"
elif [[ -n "${API_TOKEN:-}" ]]; then
    TOKEN="$API_TOKEN"; SOURCE="\$API_TOKEN"
else
    TOKEN="$(token_from_file "$ENV_FILE")"; SOURCE="$ENV_FILE"
fi
unset API_TOKEN

# curl reads the header from stdin (-H @-), so the token is never in argv.
get() {
    local path="$1"
    if [[ -n "$TOKEN" ]]; then
        printf 'Authorization: Bearer %s\n' "$TOKEN" | curl -sS --max-time 10 -H @- -o - -w '\n%{http_code}' "$BASE$path"
    else
        curl -sS --max-time 10 -o - -w '\n%{http_code}' "$BASE$path"
    fi
}

if [[ -n "$TOKEN" ]]; then
    echo "Token: from $SOURCE (not printed)"
else
    echo "Token: none found (--token-file, \$API_TOKEN, $ENV_FILE)"
fi

echo "Checking $BASE/health ..."
RAW="$(get /health)"
BODY="${RAW%$'\n'*}"
CODE="${RAW##*$'\n'}"
[[ "$CODE" == "200" ]] || { echo "/health answered HTTP $CODE" >&2; exit 1; }
echo "$BODY"

STATUS_CODE="skipped"
if [[ -n "$TOKEN" ]]; then
    RAW="$(get /status)"
    STATUS_CODE="${RAW##*$'\n'}"
fi

python3 - "$BODY" "$REQUIRE_GAPPS" "$STATUS_CODE" <<'PY'
import json, sys
body = json.loads(sys.argv[1])
require = sys.argv[2].lower() in {"1", "true", "yes"}
status_code = sys.argv[3]
auth = body.get("auth") or {}
status = body.get("status")
if auth.get("required") and not auth.get("ok"):
    if auth.get("presented"):
        raise SystemExit("the Control API rejected the token: it differs from API_TOKEN on the phone host")
    raise SystemExit("the Control API requires a token and none was sent: pass --token-file, set API_TOKEN, "
                     "or run with sudo on the phone host (reads /etc/cloud-phone/control-api.env)")
if status not in {"healthy", "ok", "degraded"}:
    raise SystemExit(f"unexpected health status: {status}")
if status_code not in {"skipped", "200"}:
    if status_code in {"401", "403"}:
        raise SystemExit(f"/status answered {status_code}: the token was rejected")
    raise SystemExit(f"/status answered HTTP {status_code}")
if not auth.get("required"):
    print("WARNING: this Control API has no API_TOKEN; anyone who reaches the port can drive the phone")
gapps = body.get("gapps") or {}
print("gapps:", json.dumps(gapps))
if require and not gapps.get("ready"):
    raise SystemExit("GApps not ready (com.android.vending / GMS missing)")
print("redroid phone health: PASS")
PY
