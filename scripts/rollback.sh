#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
load_config "${1:?Usage: rollback.sh staging|production release-before.json}"
manifest="${2:?Release manifest required}"
jq -e --arg env "$ENVIRONMENT" '.environment == $env and .baseline_verified == true and (.previous | length) == 2' "$manifest" >/dev/null ||
  fail "Manifest must contain a verified previous pair for this environment"
# Validate both before changing either service.
for service in orders-api notify-svc; do
  revision=$(jq -er --arg name "$service" '.previous[$name]' "$manifest")
  validate_revision "$service" "$revision"
  current=$(service_json "$service" | jq -er '.taskDefinition')
  echo "Current $service: $current"
  echo "Restoring $service: $revision"
done
for service in orders-api notify-svc; do
  revision=$(jq -er --arg name "$service" '.previous[$name]' "$manifest")
  aws ecs update-service --cluster "$CLUSTER" --service "${CLUSTER}-${service}" \
    --task-definition "$revision" --desired-count "$TASK_COUNT" >/dev/null
done
for service in orders-api notify-svc; do
  wait_revision "$service" "$(jq -er --arg name "$service" '.previous[$name]' "$manifest")"
done
"$SCRIPT_DIR/smoke.sh" "$BASE_URL"
echo "Rollback verified. Database schema was not reversed."
