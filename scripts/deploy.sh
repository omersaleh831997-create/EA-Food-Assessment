#!/usr/bin/env bash
# Serialize this script per environment (GitHub workflow concurrency does this).
set -Eeuo pipefail
# shellcheck source=scripts/common.sh
source "$(dirname -- "$0")/common.sh"
load_config "${1:?Usage: deploy.sh staging|production FULL_GIT_SHA}"
SHA="${2:?Full Git SHA required}"
[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || fail "Invalid Git SHA"
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="${ACCOUNT}.dkr.ecr.${AWS_REGION}.amazonaws.com"
WORK=$(mktemp -d)
MIGRATION_TASK=""
cleanup() {
  local status=$?
  trap - EXIT
  if [[ -n "$MIGRATION_TASK" ]]; then
    aws ecs stop-task --cluster "$CLUSTER" --task "$MIGRATION_TASK" --reason "Deployment interrupted" >/dev/null || true
  fi
  rm -rf -- "$WORK"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
jq -n --arg env "$ENVIRONMENT" --arg sha "$SHA" '{environment:$env,sha:$sha,previous:{},current:{},images:{}}' > release-before.json
initial=0
for service in orders-api notify-svc; do
  state=$(service_json "$service")
  old=$(jq -er '.taskDefinition' <<<"$state")
  if [[ $(jq -r '.desiredCount' <<<"$state") -gt 0 ]]; then
    check_revision "$service" "$old"
    jq --arg name "$service" --arg arn "$old" '.previous[$name]=$arn' release-before.json > "$WORK/manifest"
    mv "$WORK/manifest" release-before.json
  else
    initial=1
  fi
  template=$(jq -er --arg name "$service" '.templates[$name]' <<<"$CONFIG")
  image="${REGISTRY}/${CLUSTER}/${service}:${SHA}"
  digest=$(aws ecr describe-images --repository-name "${CLUSTER}/${service}" --image-ids "imageTag=$SHA" --query 'imageDetails[0].imageDigest' --output text)
  [[ "$digest" == sha256:* ]] || fail "Missing image for $service"
  jq --arg name "$service" --arg digest "$digest" '.images[$name]=$digest' release-before.json > "$WORK/manifest"
  mv "$WORK/manifest" release-before.json
  aws ecs describe-task-definition --task-definition "$template" --query taskDefinition --output json |
    jq --arg name "$service" --arg image "$image" '
      {family,taskRoleArn,executionRoleArn,networkMode,containerDefinitions,volumes,
       placementConstraints,requiresCompatibilities,cpu,memory,runtimePlatform,ephemeralStorage}
      | with_entries(select(.value != null))
      | .containerDefinitions |= map(if .name == $name then .image=$image else . end)' > "$WORK/$service.json"
  revision=$(aws ecs register-task-definition --cli-input-json "file://$WORK/$service.json" --query taskDefinition.taskDefinitionArn --output text)
  validate_revision "$service" "$revision"
  jq --arg name "$service" --arg arn "$revision" '.current[$name]=$arn' release-before.json > "$WORK/manifest"
  mv "$WORK/manifest" release-before.json
done
# Validate the existing baseline before labeling it known-good. Zero-task first
# deployment has no previous release and cannot be rolled back to a live service.
if [[ "$initial" == 0 ]]; then "$SCRIPT_DIR/smoke.sh" "$BASE_URL"; fi
state=$(service_json orders-api)
network=$(jq -c '.networkConfiguration' <<<"$state")
revision=$(jq -er '.current["orders-api"]' release-before.json)
command='["python","manage.py","migrate","--noinput"]'
if [[ "$ENVIRONMENT" == staging ]]; then
  command='["sh","-c","python manage.py migrate --noinput && python manage.py seed_orders"]'
fi
overrides=$(jq -cn --argjson command "$command" '{containerOverrides:[{name:"orders-api",command:$command}]}')
result=$(aws ecs run-task --cluster "$CLUSTER" --task-definition "$revision" --launch-type FARGATE \
  --platform-version 1.4.0 --count 1 --network-configuration "$network" --overrides "$overrides" --output json)
jq -e '(.failures | length) == 0 and (.tasks | length) == 1' <<<"$result" >/dev/null || fail "Migration task did not start"
MIGRATION_TASK=$(jq -er '.tasks[0].taskArn' <<<"$result")
aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$MIGRATION_TASK"
aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$MIGRATION_TASK" --output json > "$WORK/migration.json"
MIGRATION_TASK=""
jq -e '(.failures | length) == 0 and (.tasks | length) == 1 and
  ([.tasks[0].containers[] | select(.name == "orders-api") | .exitCode] == [0])' "$WORK/migration.json" >/dev/null ||
  fail "Migration failed; inspect orders-api CloudWatch logs. Services were not updated."
for service in orders-api notify-svc; do
  revision=$(jq -er --arg name "$service" '.current[$name]' release-before.json)
  aws ecs update-service --cluster "$CLUSTER" --service "${CLUSTER}-${service}" \
    --task-definition "$revision" --desired-count "$TASK_COUNT" >/dev/null
done
for service in orders-api notify-svc; do
  wait_revision "$service" "$(jq -er --arg name "$service" '.current[$name]' release-before.json)"
done
"$SCRIPT_DIR/smoke.sh" "$BASE_URL"
jq '. + {verified:true}' release-before.json > release.json
echo "Verified $ENVIRONMENT release $SHA; retain release.json and release-before.json"
