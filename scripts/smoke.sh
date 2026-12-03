#!/usr/bin/env bash
set -Eeuo pipefail
base="${1:?Usage: smoke.sh https://environment-host}"
[[ "$base" == https://* || "$base" == http://127.0.0.1:* ]] || { echo "Unexpected URL" >&2; exit 1; }
for path in orders/health notify/health; do
  curl --fail --silent --show-error --retry 5 --retry-all-errors --retry-delay 3 \
    --connect-timeout 5 --max-time 15 "$base/$path" | jq -e '.status == "ok"' >/dev/null
done
curl --fail --silent --show-error --connect-timeout 5 --max-time 15 "$base/orders" |
  jq -e '.orders | type == "array"' >/dev/null
curl --fail --silent --show-error --connect-timeout 5 --max-time 15 "$base/notify" |
  jq -e '.status == "ok"' >/dev/null
echo "Smoke tests passed: $base"
