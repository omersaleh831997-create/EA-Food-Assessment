# Operations runbook

Run from the repository root using AWS CLI v2, Bash, jq, curl, and an authorized identity. These are live operational procedures; none was executed against AWS for this assessment. The CI deployment role supports application deployment/rollback, **not** RDS restore or Terraform apply. Recovery requires an authorized incident operator. Do not print secret values or enable `set -x`.

## Application rollback

**Trigger:** new 5xx errors, unhealthy targets, failed smoke tests, sustained high CPU, ECS circuit-breaker events, or a functional regression. Check whether ECS has already rolled back one service; both services still need verification as a release pair. Pause releases. The release and rollback workflows share a concurrency group: cancel a pending production approval before dispatching emergency rollback, and confirm any in-progress migration task has stopped. A successful initial deployment must exist before rollback is possible.

1. Set the environment and inspect the current revisions and images:

```bash
export AWS_REGION=us-east-1
export ENVIRONMENT=staging                 # Or production
export CLUSTER="ea-food-$ENVIRONMENT"
export AWS_PAGER=""
for SERVICE in orders-api notify-svc; do
  CURRENT=$(aws ecs describe-services --cluster "$CLUSTER" \
    --services "$CLUSTER-$SERVICE" --query 'services[0].taskDefinition' --output text)
  echo "$SERVICE $CURRENT"
  aws ecs describe-task-definition --task-definition "$CURRENT" \
    --query 'taskDefinition.containerDefinitions[].{Name:name,Image:image}'
  aws ecs describe-services --cluster "$CLUSTER" --services "$CLUSTER-$SERVICE" \
    --query 'services[0].{Deployments:deployments,Events:events[0:5]}'
done
```

2. Find the bad release run in GitHub Actions. Download its artifact; `release-before.json` records the previous revisions and marks `baseline_verified=true` only after their stability and smoke checks pass, whereas `release.json` exists only after successful smoke tests. Confirm the previous SHA against a successful prior run and incident evidence. Do not assume task revision number minus one is a known-good release; Terraform templates and migration registrations also create revisions.

```bash
export REPOSITORY='YOUR_OWNER/YOUR_REPOSITORY'
export BAD_RUN_ID='REPLACE_WITH_NUMERIC_RUN_ID'
export BAD_SHA='REPLACE_WITH_FULL_40_CHARACTER_SHA'
gh run download "$BAD_RUN_ID" --repo "$REPOSITORY" \
  --name "$ENVIRONMENT-release-$BAD_SHA" --dir rollback-release
jq '{environment,sha,previous,current,images}' rollback-release/release-before.json
scripts/rollback.sh "$ENVIRONMENT" rollback-release/release-before.json
```

For a manifest from a separately verified good release, create a rollback input with its current pair: `jq -e 'select(.verified == true) | .previous = .current | .baseline_verified = true' good-release/release.json > rollback-release/known-good.json`, then pass that file to the script. Review the environment and both ARNs first. This is useful if the failing run stopped before capturing a complete baseline. SHA-tagged images and task revisions are retained; GitHub artifacts expire after 90 days unless archived.

The manual `Rollback` workflow provides the same operation with artifact-run provenance checks and production approval. Dispatch it on `main` with `environment`, `release_run_id`, and `release_sha`. Never run it concurrently with a local deployment.

3. Verify stability and application behavior:

```bash
aws ecs wait services-stable --cluster "$CLUSTER" \
  --services "$CLUSTER-orders-api" "$CLUSTER-notify-svc"
CONFIG=$(aws ssm get-parameter --name "/$CLUSTER/deployment" \
  --query Parameter.Value --output text)
BASE_URL=$(jq -r '.base_url' <<<"$CONFIG")
scripts/smoke.sh "$BASE_URL"             # /orders/health, /notify/health, /orders, /notify
aws logs tail "/ecs/$CLUSTER/orders-api" --since 10m
aws logs tail "/ecs/$CLUSTER/notify-svc" --since 10m
aws cloudwatch describe-alarms --alarm-name-prefix "$CLUSTER-" \
  --query 'MetricAlarms[].{Name:AlarmName,State:StateValue}'
```

The script checks exact requested revisions as well as ECS stability and HTTP results; a stable automatic rollback to another revision is a failure. It returns nonzero if an update, waiter, revision check, or smoke check fails. If rollback fails, keep deployments paused, inspect ECS events, stopped task reasons, CloudWatch logs, target health, and database readiness. Use a compatible known-good image or a forward fix; escalate database incidents to PITR below. Avoid repeated restarts that obscure evidence. Application rollback **does not undo migrations**. Destructive schema changes can prevent an old image from working; prefer expand/contract migrations and test compatibility before release.

## RDS point-in-time recovery

PITR creates a **new** RDS instance; it never overwrites the source. Preserve the original database and backups until recovered data, application behavior, and incident reconciliation are accepted. A Multi-AZ standby replicates logical mistakes and is not a substitute for PITR. Recovery duration and data loss depend on database size, load, and restorable log coverage; no untested RPO/RTO is promised. [AWS recovery behavior](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/USER_PIT.html).

1. Pause releases and all writers (including migration/seed tasks). This API is otherwise read-only. Use incident logs and business evidence to choose a UTC timestamp **before** the bad write. Verify that it lies between earliest and latest restorable times; do not simply choose “now”. Use the same environment variables as above:

```bash
export SOURCE_DB="$CLUSTER-mysql"
aws rds describe-db-instances --db-instance-identifier "$SOURCE_DB" \
  --query 'DBInstances[0].{Earliest:EarliestRestorableTime,Latest:LatestRestorableTime,Status:DBInstanceStatus}'
# Choose and independently review a timestamp in that reported interval.
export RESTORE_TIME='REPLACE_WITH_UTC_TIMESTAMP'
export RESTORED_DB="$CLUSTER-recovery-$(date -u +%Y%m%d%H%M)"
SOURCE=$(aws rds describe-db-instances --db-instance-identifier "$SOURCE_DB" \
  --query 'DBInstances[0]' --output json)
SUBNET_GROUP=$(jq -r '.DBSubnetGroup.DBSubnetGroupName' <<<"$SOURCE")
DB_SG=$(jq -r '.VpcSecurityGroups[0].VpcSecurityGroupId' <<<"$SOURCE")
PARAMETER_GROUP=$(jq -r '.DBParameterGroups[0].DBParameterGroupName' <<<"$SOURCE")
DB_CLASS=$(jq -r '.DBInstanceClass' <<<"$SOURCE")
MULTI_AZ=--no-multi-az
RETENTION=7
if [[ "$ENVIRONMENT" == production ]]; then MULTI_AZ=--multi-az; RETENTION=14; fi
aws rds restore-db-instance-to-point-in-time \
  --source-db-instance-identifier "$SOURCE_DB" \
  --target-db-instance-identifier "$RESTORED_DB" --restore-time "$RESTORE_TIME" \
  --db-instance-class "$DB_CLASS" --db-subnet-group-name "$SUBNET_GROUP" \
  --vpc-security-group-ids "$DB_SG" --db-parameter-group-name "$PARAMETER_GROUP" \
  "$MULTI_AZ" --no-publicly-accessible --deletion-protection --copy-tags-to-snapshot
aws rds wait db-instance-available --db-instance-identifier "$RESTORED_DB"
```

2. Enable RDS-managed credentials on the restored **MySQL** instance and confirm backups/security. The restore command's `--manage-master-user-password` option is documented for Oracle only, so MySQL uses a subsequent modification. Do not copy a password into Terraform. [AWS restore CLI reference](https://docs.aws.amazon.com/cli/latest/reference/rds/restore-db-instance-to-point-in-time.html).

```bash
aws rds modify-db-instance --db-instance-identifier "$RESTORED_DB" \
  --manage-master-user-password --backup-retention-period "$RETENTION" \
  --deletion-protection --apply-immediately
aws rds wait db-instance-available --db-instance-identifier "$RESTORED_DB"
RESTORED=$(aws rds describe-db-instances --db-instance-identifier "$RESTORED_DB" \
  --query 'DBInstances[0]' --output json)
jq -e '.StorageEncrypted == true and .PubliclyAccessible == false and
  .MasterUserSecret.SecretStatus == "active"' <<<"$RESTORED"
export TF_VAR_recovery_db_host=$(jq -er '.Endpoint.Address' <<<"$RESTORED")
export TF_VAR_recovery_secret_arn=$(jq -er '.MasterUserSecret.SecretArn' <<<"$RESTORED")
```

If the secret is still creating, wait and repeat the describe/check before proceeding. For an already managed restored secret, inspect its state and omit the redundant management modification if required by the API. Verify Multi-AZ, retention, security groups, TLS parameter group, and no pending modifications. Obtain only the ARN, never the secret value.

3. Prepare a controlled cutover without changing the running services. Use the existing image SHA and the restored endpoint/secret inputs. Set the usual `TF_VAR_domain_name`, `TF_VAR_certificate_arn`, `TF_VAR_github_repository`, `TF_VAR_state_bucket_name`, region, and OIDC setting as in README. The recovery inputs must be persisted in the operator's ignored environment configuration and in the plan environments before the next plan, so they are not accidentally cleared.

```bash
CURRENT=$(aws ecs describe-services --cluster "$CLUSTER" \
  --services "$CLUSTER-orders-api" --query 'services[0].taskDefinition' --output text)
IMAGE=$(aws ecs describe-task-definition --task-definition "$CURRENT" \
  --query 'taskDefinition.containerDefinitions[?name==`orders-api`].image | [0]' --output text)
export RELEASE_SHA="${IMAGE##*:}"
[[ "$RELEASE_SHA" =~ ^[0-9a-f]{40}$ ]]
export TF_VAR_image_tag="$RELEASE_SHA"
export TF_DATA_DIR="$PWD/infra/.terraform/$ENVIRONMENT"
terraform -chdir=infra init -reconfigure \
  -backend-config="environments/$ENVIRONMENT.backend.hcl"
terraform -chdir=infra plan -var-file="environments/$ENVIRONMENT.tfvars" -out=recovery.tfplan
# Authorized incident operator: inspect the plan, then explicitly approve this change.
terraform -chdir=infra apply recovery.tfplan
```

This updates the orders execution-role secret reference, task template, and SSM configuration, while the live service remains on its current revision. Do not accept a plan destroying/replacing the original database. Keep that source resource in Terraform; the recovered instance is initially operator-managed. After recovery, bring it under a **separate** Terraform resource/state before further lifecycle changes. Do not import it over the original resource or casually rename its identifier. Existing source tasks continue using their injected credentials, but new source tasks need the old secret permission; restore the prior Terraform inputs/policy before attempting an abort back to the source.

4. Validate restored records using one isolated Fargate task, **before changing service traffic**. The following command is read-only and fails if the schema lacks migrations expected by the current image:

```bash
CONFIG=$(aws ssm get-parameter --name "/$CLUSTER/deployment" --query Parameter.Value --output text)
TEMPLATE=$(jq -r '.templates["orders-api"]' <<<"$CONFIG")
NETWORK=$(aws ecs describe-services --cluster "$CLUSTER" --services "$CLUSTER-orders-api" \
  --query 'services[0].networkConfiguration' --output json)
OVERRIDES=$(jq -cn '{containerOverrides:[{name:"orders-api",command:["sh","-c",
  "python manage.py migrate --check && python manage.py shell -c \"from orders.models import Order; print(Order.objects.count()); print(list(Order.objects.values()[:10]))\""]}]}')
RESULT=$(aws ecs run-task --cluster "$CLUSTER" --task-definition "$TEMPLATE" \
  --launch-type FARGATE --platform-version 1.4.0 --count 1 \
  --network-configuration "$NETWORK" --overrides "$OVERRIDES" --output json)
jq -e '(.failures | length) == 0 and (.tasks | length) == 1' <<<"$RESULT"
TASK=$(jq -r '.tasks[0].taskArn' <<<"$RESULT")
aws ecs wait tasks-stopped --cluster "$CLUSTER" --tasks "$TASK"
aws ecs describe-tasks --cluster "$CLUSTER" --tasks "$TASK" --output json |
  jq -e '(.failures | length) == 0 and ([.tasks[0].containers[] | select(.name == "orders-api") | .exitCode] == [0])'
aws logs tail "/ecs/$CLUSTER/orders-api" --since 10m
```

Compare counts and representative records against the selected recovery point and business evidence; a successful query alone is insufficient. Restrict any sensitive output in real workloads. If migrations are missing, review schema compatibility and select the appropriate retained application image or approve the necessary forward migrations before cutover. Do not automatically run destructive migrations on unvalidated recovered data. Stop the validation task if its waiter times out.

5. Record the current live release pair for abort, confirm there are no active deploy/migration jobs, and perform the cutover with the standard serialized deployment:

```bash
scripts/deploy.sh "$ENVIRONMENT" "$RELEASE_SHA"
BASE_URL=$(jq -r '.base_url' <<<"$CONFIG")
scripts/smoke.sh "$BASE_URL"
aws logs tail "/ecs/$CLUSTER/orders-api" --since 10m
aws rds describe-db-instances --db-instance-identifier "$RESTORED_DB" \
  --query 'DBInstances[0].{Status:DBInstanceStatus,Backups:BackupRetentionPeriod,MultiAZ:MultiAZ,Endpoint:Endpoint.Address}'
```

The ordinary deploy script requires a healthy old baseline. If the source is unavailable, an incident operator may use the following exceptional cutover **only after** the isolated task and data checks pass. Record the previous revision and the incident approval. This changes only orders:

```bash
aws ecs update-service --cluster "$CLUSTER" --service "$CLUSTER-orders-api" \
  --task-definition "$TEMPLATE"
aws ecs wait services-stable --cluster "$CLUSTER" --services "$CLUSTER-orders-api"
aws ecs describe-services --cluster "$CLUSTER" --services "$CLUSTER-orders-api" --output json |
  jq -e --arg expected "$TEMPLATE" '(.failures | length) == 0 and
    .services[0].taskDefinition == $expected and
    .services[0].runningCount == .services[0].desiredCount and
    (.services[0].deployments | length) == 1 and
    .services[0].deployments[0].rolloutState == "COMPLETED"'
scripts/smoke.sh "$BASE_URL"
```

Resume writes/releases only after verification and business approval.

If recovery fails, preserve both databases and logs. To return to the original endpoint, clear both recovery inputs, review/apply the Terraform policy/template change, and deploy the prior compatible image; changing only an old task revision may fail because its old secret permission was removed. Keep the restored database for investigation. Never destroy the source merely because the new instance reports `available`; retain it until data reconciliation and recovery acceptance are complete.
