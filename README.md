# EA Food — DevOps assessment

Two small services, a reproducible local environment, and an AWS ECS Fargate deployment with controlled migrations, immutable releases, and rollback. The implementation favors a single understandable Terraform root over modules or Kubernetes.

**No AWS resources were provisioned and no images were pushed to ECR during this assessment.** Successful authenticated Terraform plans are included for [staging](docs/terraform-plans/staging-plan.txt) (69 additions) and [production](docs/terraform-plans/production-plan.txt) (71 additions), each with zero changes or deletions. They used a temporary local backend and placeholder DNS/certificate inputs. Test evidence and the planning limitations are recorded in [VALIDATION.md](docs/VALIDATION.md). Operational procedures are in [RUNBOOK.md](RUNBOOK.md).

## Architecture

This diagram represents one environment. Staging and production have separate VPCs, RDS instances, ECR repositories, IAM roles, and state keys, in the same AWS account and region. Production runs two tasks per service, distributed by ECS across both AZs. Staging runs one per service in either AZ; the second application subnet remains available for placement.

```mermaid
flowchart TB
  Internet -->|HTTPS| ALB
  ACM[ACM certificate] -.-> ALB
  GH[GitHub Actions OIDC] -->|Push or promote SHA images| ECR[ECR]
  GH -->|Migrate then deploy| ECS[ECS services]
  subgraph VPC[Environment VPC]
    ALB[Public ALB across both public subnets]
    ECS
    subgraph AZA[Availability Zone A]
      subgraph PA[Public subnet A]
        ALBA[ALB node A]
        NATA[NAT Gateway A]
      end
      subgraph AA[Private application subnet A]
        OA[orders-api task]
        NA[notify-svc task]
      end
      subgraph DA[Private database subnet A]
        DB[(RDS MySQL primary)]
      end
    end
    subgraph AZB[Availability Zone B]
      subgraph PB[Public subnet B]
        ALBB[ALB node B]
        NATB[NAT Gateway B - production]
      end
      subgraph AB[Private application subnet B]
        OB[orders-api task - production]
        NB[notify-svc task - production]
      end
      subgraph DBB[Private database subnet B]
        STANDBY[(RDS standby - production)]
      end
    end
    IGW[Internet Gateway]
    ALB --- ALBA
    ALB --- ALBB
    ALB -->|/orders and /orders/*| OA
    ALB -->|/orders and /orders/*| OB
    ALB -->|/notify and /notify/*| NA
    ALB -->|/notify and /notify/*| NB
    OA -->|MySQL TLS| DB
    OB -->|MySQL TLS| DB
    DB ---|Multi-AZ replication| STANDBY
    AA -.-> NATA
    AB -.->|production| NATB
    AB -.->|staging| NATA
    NATA --> IGW
    NATB --> IGW
    ALB --- IGW
  end
  ECR -.->|Execution role pulls| ECS
  ECS -.-> AA
  ECS -.-> AB
  SM[Secrets Manager - RDS-managed credentials] -.->|Orders execution role only| OA
  SM -.-> OB
  CW[CloudWatch logs and alarms]
  ECS --> CW
  ALB --> CW
```

The RDS primary AZ is selected by AWS; the diagram's A/B labels illustrate placement, not a fixed primary. Database route tables have no internet route. Tasks have no public IPs. The notification service has neither a database security-group path nor secret permissions. TLS terminates at the ALB; ALB-to-task HTTP remains within restricted VPC security groups.

## Repository

```text
EA-Food-Assessment/
├── apps/
│   ├── orders-api/       # Django ORM, migration, sample-data command, tests, Dockerfile
│   └── notify-svc/       # Node HTTP service, endpoint tests, npm lockfile, Dockerfile
├── infra/               # Network, ALB, ECS, RDS, IAM, ECR, monitoring, outputs
│   ├── environments/    # Separate tfvars and example backend configurations
│   └── tests/           # Mock-provider staging/production plans and safety test
├── .github/workflows/   # Reusable CI, PR plans, approved release, rollback
├── scripts/             # Deployment, image promotion, smoke tests, rollback
│   └── tests/           # AWS CLI test double; success and failure-path tests
├── docs/
│   ├── VALIDATION.md     # Executed checks and requirement coverage
│   └── terraform-plans/ # Sanitized authenticated staging/production plan text
├── docker-compose.yml
├── .env.example
├── README.md
└── RUNBOOK.md
```

## Run locally

Prerequisites: Docker Engine with Compose v2, Bash, curl, jq, and free localhost ports 8000 and 3000. No AWS account, Python, or Node installation is needed to run the containers. Linux x86-64 was tested; builds target x86-64 for Fargate. The initial build downloads public images, packages, and the public AWS RDS CA bundle.

```bash
git clone https://github.com/omersaleh831997-create/EA-Food-Assessment.git
cd EA-Food-Assessment
docker compose up --build -d
docker compose ps
curl --fail http://127.0.0.1:8000/health
curl --fail http://127.0.0.1:8000/orders
curl --fail http://127.0.0.1:3000/health
curl --fail http://127.0.0.1:3000/notify
scripts/validate-local.sh
```

Wait for Compose health checks before the first request. `/orders` returns three records read from MySQL, such as `DEMO-001 / Vegetable bowl / 2`. The local orders command waits for database readiness, runs migrations under a MySQL advisory lock, and seeds records idempotently. MySQL has a persistent named volume and no host port. Only application ports are bound to loopback. Defaults are disposable development credentials; optionally copy `.env.example` to `.env` to change them. Changing credentials after volume creation does not change existing MySQL users.

```bash
docker compose logs -f orders-api notify-svc
docker compose down       # Retains the database volume
# Only to discard this project's local sample database:
docker compose down -v
```

`/orders`, `/orders/`, and `/orders/health` work through the ALB orders rule; `/notify`, `/notify/`, and `/notify/health` work through its notify rule. Target groups probe each service directly at `/health`. The ALB root and unknown routing prefixes return JSON 404. Unknown subpaths return application 404. The production database starts empty; automatic sample-data seeding is limited to local and staging.

## Tests

Native development requires Python 3.12, a C compiler, pkg-config, MySQL client development headers, and Node 22. On Debian/Ubuntu install `build-essential default-libmysqlclient-dev pkg-config python3-venv` before Python dependencies.

```bash
cd apps/orders-api
python3.12 -m venv .venv
. .venv/bin/activate
pip install -r requirements-dev.txt
ruff check .
python manage.py check --settings=config.test_settings
python manage.py makemigrations --check --dry-run --settings=config.test_settings
python manage.py test --settings=config.test_settings
deactivate
cd ../notify-svc
npm ci --ignore-scripts
npm run lint
npm test
cd ../..
python3 -m unittest discover -s scripts/tests -v
for script in scripts/*.sh; do bash -n "$script"; done
shellcheck -x scripts/*.sh
scripts/validate-local.sh
```

Python unit tests use SQLite for speed; the Compose integration check separately proves real MySQL migrations and ORM reads. Bash behavior tests simulate AWS responses and test migration failures, service wait failures, circuit-breaker rollback detection, successful rollback, and failed rollback. They do not prove live IAM or AWS behavior.

Terraform 1.9.3 and the locked AWS provider are used. No credentials are needed for these commands:

```bash
terraform -chdir=infra fmt -check -recursive
terraform -chdir=infra init -backend=false -input=false
terraform -chdir=infra validate
terraform -chdir=infra test -verbose -no-color
```

The thirteen Terraform test runs use a mocked provider and synthetic identifiers. `-verbose -no-color` prints genuine Terraform-generated plan details in the terminal and the CI step **Terraform validation and verbose mocked plans (no AWS)**. This is **mocked plan output, not an authenticated AWS plan**; it cannot prove AWS permissions or resource availability. The ignored `.terraform/` directory can be deleted and recreated by `init`.

## Authenticated Terraform plan evidence

The supplied sanitized outputs record successful read-only AWS-authenticated planning with Terraform 1.9.3 and AWS provider 5.100.0. Both contain a completed plan summary and no error or warning diagnostics; the resource blocks match the reported counts.

| Environment | Add | Change | Destroy | Full plan |
|---|---:|---:|---:|---|
| Staging | 69 | 0 | 0 | [staging-plan.txt](docs/terraform-plans/staging-plan.txt) |
| Production | 71 | 0 | 0 | [production-plan.txt](docs/terraform-plans/production-plan.txt) |

The evidence notes record successful STS identity verification with an explicitly supplied sandbox profile. Planning used isolated temporary copies with a local backend, reserved `.invalid` hostnames, a dummy ACM certificate identifier, and a placeholder state bucket. `create_oidc_provider=false` and `enable_services=false` kept OIDC creation disabled and both services at zero tasks. Production's extra NAT Gateway and Elastic IP account for its two additional resources. Account/principal identifiers are redacted; no credentials or secret values were found in the reviewed text.

These plans establish authenticated planning, but do not validate the S3/DynamoDB backend, a real certificate/domain, deployment-role permissions, or running AWS services. No apply or AWS resource creation occurred. Only the reviewed sanitized text is published; binary plans and state remain excluded. See [validation details](docs/VALIDATION.md#authenticated-terraform-plan-evidence) for provenance and review limits.

## AWS prerequisites and state

Terraform rejects invalid hostnames, cross-region certificate ARNs, non-positive/fractional task counts, and VPC CIDRs that would produce invalid subnet sizes. The VPC CIDR supports IPv4 prefixes /16 through /20; each subnet adds eight prefix bits.

A future deployment needs an explicitly authorized AWS account, Terraform operator identity, AWS CLI v2, an issued ACM certificate in the selected region, and a DNS name covered by that certificate. Supply actual values; this repository contains no deployable certificate ARN or domain. Request and validate the ACM certificate through DNS before provisioning the listener. After provisioning, create a Route 53 alias using `alb_dns_name` / `alb_zone_id`, or a DNS CNAME for a non-apex hostname. DNS creation and certificate issuance remain operator prerequisites.

Bootstrap the backend **outside this Terraform state** using your organization's infrastructure process: an S3 bucket with Block Public Access, bucket-owner-enforced ownership, versioning, default SSE-S3 encryption, and a bucket policy denying non-TLS requests; plus a DynamoDB on-demand table with string partition key `LockID`. Restrict the operator to the required bucket prefix and lock table. Keep backend resources after environment teardown. Terraform 1.9 uses DynamoDB locking; S3-native locking would require a coordinated Terraform upgrade. A customer-managed KMS key is a valid stronger alternative, but also requires scoped KMS access in the plan role. No backend bootstrap command was executed here.

Copy each `*.backend.hcl.example` to the corresponding ignored `*.backend.hcl`, replace bucket/table names, and keep separate state keys. Use separate `TF_DATA_DIR` directories so switching environments cannot accidentally reuse backend metadata.

Set the common non-secret inputs in your operator shell:

```bash
export AWS_REGION=us-east-1
export TF_VAR_aws_region="$AWS_REGION"
export TF_VAR_github_repository='YOUR_OWNER/YOUR_REPOSITORY'
export TF_VAR_state_bucket_name='YOUR_EXISTING_STATE_BUCKET'
export TF_VAR_domain_name='YOUR_STAGING_DNS_NAME'
export TF_VAR_certificate_arn='YOUR_ISSUED_STAGING_ACM_CERTIFICATE_ARN'
export TF_VAR_create_oidc_provider=false
# Set true only in staging if this account has no GitHub OIDC provider.
# The provider is account-global; production must reuse it, never create a duplicate.
export TF_DATA_DIR="$PWD/infra/.terraform/staging"
terraform -chdir=infra init -reconfigure \
  -backend-config=environments/staging.backend.hcl
terraform -chdir=infra plan -var-file=environments/staging.tfvars -out=staging.tfplan
```

For a real production plan, set the production DNS/certificate values and then:

```bash
export TF_DATA_DIR="$PWD/infra/.terraform/production"
terraform -chdir=infra init -reconfigure \
  -backend-config=environments/production.backend.hcl
terraform -chdir=infra plan -var-file=environments/production.tfvars -out=production.tfplan
```

These commands describe deployment-ready planning with the real remote backend and DNS/certificate inputs. The completed assessment plans linked above instead used isolated local backends and documented placeholders. Treat binary plans, unsanitized output, and state as sensitive and never commit or upload them to public artifacts. Only a separately authorized operator applies a fresh reviewed saved plan. GitHub has no infrastructure apply job or apply-capable role.

## Initial deployment and ownership

1. Bootstrap remote state, DNS/certificate prerequisites, and GitHub environments described below. With authorized operator credentials, review a real plan and explicitly approve its apply. Apply staging first; then production with its own state and configuration. The default `enable_services=false` creates ECS services with **zero tasks**. Placeholder SHA task templates therefore cannot attempt to pull nonexistent images. ECR, RDS, logs, listeners, roles, and the non-secret SSM configuration exist before the first release.
2. Configure GitHub variables from Terraform outputs, point DNS at each ALB, and verify the certificate. Leave `AWS_CONFIGURED` unset until both environments and protections are ready. Set it to `true` afterward.
3. Merge reviewed code to `main`. CI builds and pushes SHA images, registers deployment revisions from the Terraform-owned templates, starts **one** orders migration task using the orders network and execution role, checks its exit code, then updates both services to the configured task count. Migration failure prevents service updates. The migration task has a bounded waiter and is stopped and awaited if interrupted or timed out. `migrate_release` holds a connection-scoped MySQL advisory lock through migration and optional seeding; an overlapping invocation fails before any schema work, including manual or orphaned tasks outside workflow concurrency.
4. After staging stability and HTTPS smoke checks pass, approve the production GitHub environment. The pipeline validates both recorded staging image digests before any registry action, copies them into immutable production repositories, verifies digest equality, and repeats the controlled deployment. No production image rebuild occurs. Registry authorization/network errors fail the job; only an explicit image-not-found response permits an initial push.

Terraform owns the task-definition **templates**, network configuration, roles, and non-secret SSM parameter `/<cluster>/deployment`. CI registers revisions from those templates and owns the service's running revision and desired count. `ignore_changes` on those two service attributes prevents Terraform from undoing deployments or bootstrap scaling. Templates may still reference the zero placeholder SHA; CI always replaces it before running a task. Infrastructure changes to task configuration take effect on the next deployment. Adjust desired count through SSM's Terraform-owned `task_count` and redeploy; Terraform deliberately does not resize a running service directly. Do not use `family:latest` to find templates or rollback revisions.

| Configuration | Staging | Production |
|---|---|---|
| Tasks per service | 1, 0.25 vCPU / 512 MiB | 2, same size, AZ rebalancing |
| NAT Gateways | 1 shared across AZs | 1 per AZ |
| RDS | db.t4g.micro, Single-AZ | db.t4g.small, Multi-AZ |
| Initial gp3 storage | 20 GiB, autoscale to 100 | Same |
| Backup retention | 7 days | 14 days |
| Deletion protection | Off; final snapshot retained | On for RDS and ALB |
| Application log retention | 14 days | 30 days |

## GitHub Actions configuration

Create deployment environments **before enabling release jobs**. Environment protection cannot be enforced by a workflow YAML file alone.

| Environment | Required configuration |
|---|---|
| `staging` | Allow only `main`; `DEPLOY_ROLE_ARN`, `AWS_REGION` |
| `production` | Allow only `main`; required reviewer, prevent self-review, disable administrator bypass; `DEPLOY_ROLE_ARN`, `AWS_REGION` |
| `terraform-plan-staging` | Required trusted reviewer, prevent self-review; variables below |
| `terraform-plan-production` | Required trusted reviewer, prevent self-review; variables below |

Both plan environments need `PLAN_ROLE_ARN`, `AWS_REGION`, `STATE_REGION`, `STATE_BUCKET`, `DOMAIN_NAME`, `CERTIFICATE_ARN`, and `CREATE_OIDC_PROVIDER` matching the deployed environment. After PITR, also set `RECOVERY_DB_HOST` and `RECOVERY_SECRET_ARN` to the recovered endpoint and secret ARN. Deployment and plan role ARNs come from the matching Terraform state outputs. Set repository variable `AWS_CONFIGURED=true` only when ready. Protect `main` against direct pushes; require CI and review, including review of workflow, Terraform, and deployment-script changes. Provision GitHub environments with reviewer support appropriate to the repository visibility/plan; without the required reviewer rule, production is **not** protected and must remain disabled.

- **PR:** `pull-request.yml` calls the read-only `ci.yml` checks, then runs separately protected plan jobs. The reusable checks never request an OIDC token. Python/Node lint and tests, two image builds, MySQL integration checks, Bash checks, Terraform fmt/init/validate/mock tests. An authenticated read-only plan for each environment is available only for an internal PR after its plan-environment approval. Review the **exact PR head SHA**, Terraform providers, and executable code before approving; Terraform planning executes code. No `pull_request_target` is used. Fork PRs get no AWS identity and skip real plans. To plan a fork contribution, a maintainer must review it and transfer the reviewed commit to an internal branch. Offline checks remain mandatory for every PR.
- **Main:** repeats checks, publishes SHA images, migrates once, deploys staging, waits, and smoke-tests. Failures return a nonzero job status. ECS stability alone is insufficient: scripts also check the requested revision, desired/running counts, and `COMPLETED` rollout state, detecting an automatic ECS rollback.
- **Production:** waits for human environment approval after staging succeeds. Promotion reads the digest manifest from that same workflow run. Artifacts include both before/after task-definition ARNs and SHA/digests, retained for 90 days. Archive successful manifests longer if your rollback policy needs them. The first deployment has no previous live release. Rollback accepts only a manifest with `baseline_verified=true`; a failed retry removes any stale `release.json` before starting.
- **Concurrency:** release and rollback share one non-cancelling concurrency group to prevent concurrent migrations. A pending production approval holds that group. Cancel the completed-staging run's pending production job/run before emergency rollback; do not cancel an active migration without checking its stopped status. Run local deployment scripts only during an exclusive maintenance window with workflows paused.

The plan role can read infrastructure and the environment's state object; it cannot read secret values, run tasks, pass roles, or apply infrastructure. Public PR logs must still be reviewed for intentionally added outputs. Binary plans and unsanitized output are not uploaded as public artifacts; the assessment evidence is separately reviewed sanitized text. PR plans use `-lock=false` because this role cannot write the state lock; an operator must create a fresh locked plan before any approved apply.

## Rollback and recovery

```bash
export AWS_REGION=us-east-1
# Authenticate as an authorized operator; download the bad release's manifest first.
scripts/rollback.sh staging path/to/release-before.json
```

Alternatively dispatch the `Rollback` workflow on `main` with the environment, originating release run ID, and SHA. It validates artifact provenance, restores **both** previous revisions, waits for stability, verifies exact revisions, and runs HTTPS smoke tests. Production still requires its environment reviewer. ECS circuit breakers provide per-service automatic rollback; the explicit rollback script restores the coordinated pair. No database schema reversal is attempted. Use backward-compatible expand/contract migrations. Full commands, failure handling, and RDS PITR cutover are in [RUNBOOK.md](RUNBOOK.md).

## Security and operational decisions

- Both Dockerfiles use multiple stages and non-root runtime users. Runtime images omit build tools and Node development dependencies. Base images, application dependencies, and third-party GitHub Actions are pinned; npm and Terraform lockfiles are committed. Action SHAs were resolved from the official repositories, including the underlying commit of annotated tags. Review release changes before updating these pins. No real secret is in the repository, image, Terraform variable, or Terraform state. The only literal passwords are clearly marked disposable Compose examples.
- RDS manages its master password and its Secrets Manager secret. ECS injects JSON `username` and `password` references at launch; only the orders execution role may retrieve that specific secret. Notification has a separate execution role and no database access. Application task roles are omitted because neither application calls AWS APIs. RDS uses encryption at rest and requires TLS; mysqlclient verifies the RDS certificate and hostname against AWS's public CA bundle.
- The demonstration uses the RDS master account for application queries and migrations to avoid creating a password through Terraform. This is deliberately documented excess **database** privilege. A production improvement is separate least-privilege application and migration users with managed rotation. Environment injection does not refresh running tasks after rotation: coordinate a forced orders deployment after secret rotation, or add automatic refresh/rotation integration. Unexpected rotation can temporarily fail readiness checks. See [AWS ECS secret injection behavior](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/secrets-envvar-secrets-manager.html).
- Django always has `DEBUG=False`. Host validation applies to application routes. Only exact `/health` bypasses host validation because ALB probes send the task's private IP; that endpoint never reflects Host or constructs URLs. This minimal API has no sessions, cookies, authentication, forms, or signing. Its process-local random Django key is sufficient for this scope; add a shared Secrets Manager key before introducing signed state.
- ALB permits 80/443 and redirects HTTP. Application ingress comes only from the ALB SG. Only orders can reach RDS on 3306. Tasks permit outbound HTTPS for ECR, Secrets Manager, CloudWatch, and registry layers via NAT; VPC DNS uses the Amazon resolver. No broad all-port egress is present. Restricting HTTPS by destination would require endpoints/proxying and is outside this small assessment.
- IAM wildcard resources are limited to APIs requiring them (ECR authentication, ECS registration/description and certain Describe/List APIs). Other deployment writes are scoped to this environment; `PassRole` is limited to its execution roles and ECS tasks. OIDC binds both audience and exact repository/environment. Branch restrictions are enforced by GitHub environments.
- ECR encrypts images, scans on push, prevents SHA tag overwrite, and expires untagged images after seven days. Tagged releases are retained for rollback; periodically prune only releases outside an agreed rollback window after checking all running revisions/manifests. Scanning is enabled but vulnerability findings do not yet gate deployment.

## Monitoring and backups

CloudWatch receives stdout/stderr from both services. CPU alarms fire above 80% for five consecutive one-minute samples, allowing short bursts. Each target group's maximum unhealthy count must exceed zero in two of three minutes. A metric-math alarm divides target and ALB 5xx errors by all completed target responses (2xx–5xx) plus ALB 5xx responses, and fires above 5% in two of three minutes. This avoids double-counting ALB failures already included in `RequestCount`. ALB-only redirects and rejected/default requests do not dilute this application error signal. The metric definitions are documented by [AWS](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/load-balancer-cloudwatch-metrics.html). `FILL` and a zero-denominator guard handle idle periods. Missing data is non-breaching; this is not a separate no-traffic/zero-task alert.

Supply existing SNS topic ARNs through `alarm_actions` to route notifications; the default empty list creates visible CloudWatch alarms without paging anyone. Topics and subscriptions are external prerequisites if notifications are required. Seven days of staging backups cover a weekly testing cycle at low cost. Fourteen production days provide a longer window for delayed discovery of corruption. Retention is configurable and does not guarantee a 14-day RPO; RPO depends on the latest restorable transaction-log time. PITR restores a **new instance**. Multi-AZ improves availability, not protection from logical deletion. Final snapshots are retained, with unique names needed if recreating/deleting the same environment repeatedly.

## Trade-offs and next steps

Fargate avoids a Kubernetes control plane and worker maintenance for two small services. Staging deliberately tolerates a single-task, Single-AZ database, and single-NAT failure. Production adds tasks, RDS standby, and NAT per AZ, at a higher fixed cost. Single staging NAT can incur cross-AZ transfer and makes both application subnets depend on one AZ for outbound access. Immutable SHA tags plus verified digests make releases traceable and rollback reproducible. Rolling deployment temporarily doubles task count; applications and migrations must stay compatible during that overlap.

With more time: separate database users and coordinated rotation, automated updates of pinned actions/dependencies and vulnerability gates, autoscaling informed by load tests, request tracing and no-healthy-target alerting, and regularly exercised restore drills with measured RPO/RTO. No extra platform is necessary for this assessment.

## Approximate monthly AWS cost

USD, **us-east-1**, 730 hours/month, Linux x86 Fargate On-Demand, two staging/four production tasks at 0.25 vCPU and 0.5 GiB each. Estimate assumes one ALB/environment averaging 1 LCU, 20 GiB database storage, 20 GiB NAT processing per environment, 5/10 GiB log ingestion, 10/20 GiB retained ECR layers, 1,000 secret API reads, and light traffic. No free tier, credits, commitments, tax, or support plan is included. RDS instance and storage rates below are **planning assumptions not independently verified by a live AWS quote**; all totals are approximate.

| Service / assumption | Staging | Production |
|---|---:|---:|
| Fargate: $0.04048/vCPU-h + $0.004445/GiB-h | $18.02 | $36.04 |
| ALB: $0.0225/h + 1 LCU at $0.008/h | $22.27 | $22.27 |
| NAT: $0.045/h, one/two gateways + 20 GiB × $0.045 | $33.75 | $66.60 |
| Public IPv4: 2 ALB + 1/2 NAT addresses × $0.005/h | $10.95 | $14.60 |
| RDS compute: assumed $0.016/h micro / $0.064/h Multi-AZ small | $11.68 | $46.72 |
| RDS gp3: assumed $0.115/GiB-month, doubled for Multi-AZ | $2.30 | $4.60 |
| Secrets Manager: one secret + 1,000 reads | $0.41 | $0.41 |
| CloudWatch: logs ingestion/storage + metric alarms, allowance | $3.50 | $6.50 |
| ECR: $0.10/GiB-month | $1.00 | $2.00 |
| Cross-AZ / internet data transfer allowance | $2.00 | $2.00 |
| Remote state and lock requests allowance | $0.25 | $0.25 |
| **Estimated total** | **$106.13** | **$201.99** |

**Combined: approximately $308/month.** Budget roughly $310–350/month until measured. Native ECS metrics have no custom-metric ingestion in this design; the metric-math alarm evaluates five underlying metrics. Backup storage is assumed within the active database's included allowance; retained snapshots, high database churn, autoscaled storage, burstable CPU credits, load, log volume, extra ALB IPs, and image accumulation increase cost. Internet traffic allowance is only a small planning reserve; AWS's account-level free transfer allowance is not relied on. DNS/domain registration is excluded because DNS hosting is an existing prerequisite. Standard non-exportable ACM public certificates used by ALB, IAM, and standard SSM parameters have no separate fixed charge here. Short migration tasks add negligible compute at this scale.

Official references: [Fargate](https://aws.amazon.com/fargate/pricing/), [AWS Fargate rate example](https://docs.aws.amazon.com/solutions/latest/prebid-server-deployment-on-aws/cost1.html), [ALB](https://aws.amazon.com/elasticloadbalancing/pricing/), [NAT and public IPv4](https://aws.amazon.com/vpc/pricing/), [RDS MySQL](https://aws.amazon.com/rds/mysql/pricing/), [Secrets Manager](https://aws.amazon.com/secrets-manager/pricing/), [CloudWatch](https://aws.amazon.com/cloudwatch/pricing/), and [ECR](https://aws.amazon.com/ecr/pricing/). Recalculate in AWS Pricing Calculator for the actual account, region, and workload before approval.

## Validation and limitations

See [the recorded validation results](docs/VALIDATION.md). Local application/container checks, Terraform schema/mock checks, and authenticated staging/production plans are complete. Remote-backend planning with real deployment inputs, deployment-role authorization, DNS/TLS, live ECS deployment/rollback, alarms, and PITR still require the prerequisites above. No test results or Terraform plan outputs have been invented.

[Successful GitHub Actions execution](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47310130764) for commit `3263ae1` completed on 4 December 2026: Python/Node checks, Terraform validation and 13 mock tests, 23 script behavior tests, both Docker builds, and real MySQL integration passed. The staging and production deployment jobs were **skipped**, because `AWS_CONFIGURED` was unset. This run validates the code locally on a GitHub runner; it does not claim a live AWS deployment.

[Final submission-review CI execution](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47315966644) for commit `7f904b5` also passed all checks. Its [checks job](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47315966644/job/144982968541) contains the full **verbose mocked-provider plans**, including staging (69 additions), production (71 additions), and `Success! 13 passed, 0 failed.` Open **Terraform validation and verbose mocked plans (no AWS)** to inspect the output. AWS deployment jobs were again skipped.

## Repository and publication

Repository: [omersaleh831997-create/EA-Food-Assessment](https://github.com/omersaleh831997-create/EA-Food-Assessment). Publication was authorized after local validation. The project preserves its checkpoint commits on `main`. To publish a copy to another empty repository:

```bash
cd EA-Food-Assessment
git status --short
git log -5 --oneline
# Review the committed source and documented external prerequisites.
git branch -M main
git remote add origin https://github.com/YOUR_OWNER/YOUR_REPOSITORY.git
git push -u origin main
```

For a source-only copy without `.git`, first run `git init`, `git add .`, `git commit -m "Implement EA Food DevOps assessment"`, and `git branch -M main`.

If the copy already has an `origin`, use `git remote set-url origin` instead of `git remote add origin`. Configure protected environments before setting `AWS_CONFIGURED=true`; code publication does not require AWS deployment.
