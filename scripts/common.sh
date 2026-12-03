#!/usr/bin/env bash
# Shared by deploy and rollback. Never enable shell tracing around AWS commands.
set -Eeuo pipefail
export AWS_PAGER=""
# shellcheck disable=SC2034 # Used by scripts sourcing this library.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
fail() { echo "ERROR: $*" >&2; exit 1; }
load_config() {
  ENVIRONMENT="$1"
  [[ "$ENVIRONMENT" == staging || "$ENVIRONMENT" == production ]] || fail "Invalid environment"
  : "${AWS_REGION:?Set AWS_REGION}"
  CONFIG=$(aws ssm get-parameter --name "/ea-food-${ENVIRONMENT}/deployment" --query Parameter.Value --output text)
  CLUSTER=$(jq -er '.cluster' <<<"$CONFIG")
  BASE_URL=$(jq -er '.base_url' <<<"$CONFIG")
  # shellcheck disable=SC2034 # Used by deploy.sh and rollback.sh.
  TASK_COUNT=$(jq -er '.task_count' <<<"$CONFIG")
  [[ "$CLUSTER" == "ea-food-${ENVIRONMENT}" ]] || fail "Unexpected cluster"
  [[ "$BASE_URL" == https://* ]] || fail "HTTPS URL required"
  [[ "$TASK_COUNT" =~ ^[1-9][0-9]*$ ]] || fail "Configured task count must be a positive integer"
}
service_json() {
  aws ecs describe-services --cluster "$CLUSTER" --services "${CLUSTER}-$1" --output json |
    jq -e 'if (.failures | length) == 0 and (.services | length) == 1 then .services[0] else error("Service not found") end'
}
check_revision() {
  local service="$1" expected="$2" state
  state=$(service_json "$service")
  jq -e --arg expected "$expected" '
    .taskDefinition == $expected and .desiredCount > 0 and
    .runningCount == .desiredCount and .pendingCount == 0 and
    (.deployments | length) == 1 and
    .deployments[0].taskDefinition == $expected and
    .deployments[0].rolloutState == "COMPLETED"' <<<"$state" >/dev/null ||
      fail "$service is not running the requested healthy revision (possible circuit-breaker rollback)"
}
wait_revision() {
  aws ecs wait services-stable --cluster "$CLUSTER" --services "${CLUSTER}-$1"
  check_revision "$1" "$2"
}
validate_revision() {
  local service="$1" arn="$2"
  [[ "$arn" =~ ^arn:aws:ecs:${AWS_REGION}:[0-9]{12}:task-definition/${CLUSTER}-${service}:[0-9]+$ ]] || fail "Invalid $service revision"
  aws ecs describe-task-definition --task-definition "$arn" --query taskDefinition --output json |
    jq -e --arg family "${CLUSTER}-${service}" --arg name "$service" '
      .family == $family and .status == "ACTIVE" and
      ([.containerDefinitions[] | select(.name == $name) | .image | test(":[0-9a-f]{40}$")] == [true])' >/dev/null ||
      fail "Revision must be active and use a SHA-tagged image"
}
