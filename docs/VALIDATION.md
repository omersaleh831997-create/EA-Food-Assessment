# Validation evidence and final requirement review

Initial local validation was performed on 3 December 2026; the final submission review and verbose mocked-provider run were performed on 4 December 2026. Those checks did not use AWS credentials. Subsequently supplied sanitized evidence records successful authenticated staging and production plans using an explicitly authorized sandbox profile. Both files were reviewed and added on 6 December 2026; the files do not record their execution date or process exit code. No Terraform apply, ECR push, or infrastructure creation was performed. GitHub publication was separately authorized and completed.

## Authenticated Terraform plan evidence

| Environment | Actual plan summary | Reviewed evidence |
|---|---|---|
| Staging | **69 to add, 0 to change, 0 to destroy** | [staging-plan.txt](terraform-plans/staging-plan.txt) |
| Production | **71 to add, 0 to change, 0 to destroy** | [production-plan.txt](terraform-plans/production-plan.txt) |

Both supplied files contain complete Terraform resource plans and final summaries, with no error or warning diagnostics. The counts independently match 69 staging and 71 production resource creation blocks. Production adds a second NAT Gateway and Elastic IP. Environment names, VPC CIDRs, database sizes, backup/log retention, Multi-AZ and deletion-protection settings match the committed environment configurations; both ECS services retain zero-task bootstrap.

The provenance notes identify Terraform 1.9.3, AWS provider 5.100.0, successful `aws sts get-caller-identity` verification with an explicitly supplied sandbox profile, and read-only AWS planning. Planning ran in isolated temporary copies whose S3 backend was replaced with `backend "local" {}`. Inputs used `staging.example.invalid` / `production.example.invalid`, a dummy ACM certificate identifier, `planning-only-placeholder-state-bucket`, and `create_oidc_provider=false`. No certificate or backend bucket was queried or created. No apply or resource mutation occurred.

These are supplied authenticated plan records, separate from the mocked CI evidence below. This documentation update reviewed existing outputs; it did not rerun Terraform or independently repeat STS authentication. Successful plan summaries are the execution evidence; an original exit status is not available. The plans do not demonstrate remote-state access, usable ACM/DNS inputs, authorization of the generated deployment/plan roles, resource availability at apply time, or live deployment/recovery behavior.

The full text was reviewed for credentials, account/principal identifiers, certificate details, and secret-bearing fields. Account identifiers are already replaced with `[REDACTED_AWS_ACCOUNT_ID]`; no unredacted account numbers, access keys, tokens, private keys, or secret values were found. Database secrets remain unknown computed attributes. The published copies normalize line endings and repair three escape-character typos in each explanatory header (`aws`, `terraform`, `backend`); the Terraform plan bodies are otherwise unchanged. Binary plans and state are not included.

## CI and genuine mocked plan evidence

The [successful GitHub Actions run for `3263ae1`](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47310130764) completed on 4 December 2026. Its checks job passed Python/Node lint and tests, Terraform validation/mock tests, script tests, Docker builds and MySQL integration. Its staging and production jobs were **skipped**. The repository variable `AWS_CONFIGURED` was confirmed unset during this review.

The [final review run for `7f904b5`](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47315966644) passed the same checks, now with full verbose mocked plan output in its [checks job](https://github.com/omersaleh831997-create/EA-Food-Assessment/actions/runs/47315966644/job/144982968541). Expand **Terraform validation and verbose mocked plans (no AWS)**. Staging and production deployment jobs were again skipped. GitHub emitted a non-failing warning that some pinned actions declare Node 20 and are being run on Node 24; those steps passed. Action-version maintenance remains a future update, not a failed check or application runtime change.

The final review executed this command with Terraform 1.9.3 and the locked AWS provider 5.100.0:

```bash
terraform -chdir=infra init -backend=false -input=false -lockfile=readonly
terraform -chdir=infra test -verbose -no-color
```

**This is mocked-provider plan output, not an authenticated AWS plan.** The actual command exited with status 0 and generated 647,053 bytes of verbose text locally. The following lines are copied from that output; intervening resource blocks and other tests are omitted:

```text
  run "staging"... pass
...
Plan: 69 to add, 0 to change, 0 to destroy.
...
  run "production"... pass
...
Plan: 71 to add, 0 to change, 0 to destroy.
...
Success! 13 passed, 0 failed.
```

The staging test exercises zero-task bootstrap; the production test supplies a synthetic SHA and enables two tasks per service. Rejection tests intentionally supply invalid inputs and expect validation failures; their partial plan counts are not deployable environment plans. All runs use `command = plan` and the `mock_provider "aws"` declared in `infra/tests/environments.tftest.hcl`. Account IDs, domains, certificate/secret identifiers, and the IAM policy-document data source are test fixtures. Computed attributes can remain unknown; actual IAM authorization and AWS availability are not verified.

The complete local output is retained in ignored `validation-output/terraform-mocked-plans.log`. The reusable CI workflow now executes the same verbose command under **Terraform validation and verbose mocked plans (no AWS)**, preceded by an explicit mocked-output label. Expand that step to inspect complete plan details; no binary plan or Terraform state is published. Local AWS environment credentials were cleared for the test, credential/config files were redirected to `/dev/null`, and metadata access was disabled. CI uses no AWS identity for this job.

## Executed checks

| Check | Actual result |
|---|---|
| Python dependency installation | Passed during multi-stage build; pinned packages also installed/checked in a disposable test container |
| Ruff 0.17.6 | Passed |
| Django system checks | Passed, no issues |
| Migration/model consistency | `makemigrations --check --dry-run` passed, no changes |
| Django endpoint tests | **10 passed**, including database errors, host validation, ORM reads, seed idempotency, and migration lock behavior |
| Node dependency installation | Final `npm ci --ignore-scripts` executed from committed lockfile |
| ESLint 10.16.0 | Passed |
| Node test runner | **1 suite passed**, exercising both health routes, two notify paths, per-request logs, query strings, malformed paths, 404 and 405 |
| Docker builds | Both final digest-pinned multi-stage images built successfully |
| Compose configuration/startup | Passed with default ports and custom `.env` ports; temporary file removed and defaults restored |
| MySQL data and ORM integration | SQL and GET `/orders` returned DEMO-001, DEMO-002, DEMO-003 |
| Local endpoints | Orders `/health`, `/orders`; notification `/health`, `/notify`: HTTP 200 with expected JSON |
| Runtime identities | orders-api **UID 10001**; notify-svc **UID 1000** |
| Read-only application filesystems | Both inspected and verified; Gunicorn uses `/dev/shm` for worker temporary files |
| Notification logging | Health-request messages verified in container logs |
| MySQL migration serialization | Real competing invocation rejected while advisory lock held; retry succeeded after lock release |
| Real MySQL interruption | Stopped local MySQL; orders `/health` and `/orders` returned sanitized **503** JSON |
| MySQL recovery/persistence | Restarted database; all three records remained and ORM reads recovered |
| Graceful notification shutdown | SIGTERM generated shutdown log, exited **0**, restarted healthy |
| Terraform formatting | `terraform fmt -check -recursive` passed |
| Terraform initialization | `terraform init -backend=false` passed with signed AWS provider 5.100.0 and committed lockfile |
| Terraform validation | `terraform validate` passed |
| Mocked Terraform tests | **13 passed**: staging/production plans, security controls, and rejection of unsafe production/input/recovery settings, including a running service with a bootstrap placeholder image |
| Authenticated AWS plans | **Successful supplied outputs reviewed**: [staging](terraform-plans/staging-plan.txt) **69 add / 0 change / 0 destroy**; [production](terraform-plans/production-plan.txt) **71 add / 0 change / 0 destroy**; authenticated sandbox profile, temporary local backend and placeholder DNS/ACM/state inputs; no apply |
| Bash syntax and ShellCheck 0.10.0 | Passed for every script |
| Deployment/rollback behavior | **23 tests passed** using fake AWS CLI/curl; includes migration failure, waiter timeout cleanup, automatic rollback detection, successful pair rollback, rollback failure, bootstrap, stale manifest rejection, image promotion/digest/error handling, invalid task counts, and failed rollback lookups |
| GitHub Actions syntax | actionlint 1.7.7 passed for all four workflows |
| Documentation command syntax | Every Bash code block parsed successfully; AWS commands were reviewed against implementation and relevant official documentation |
| Python vulnerability audit | pip-audit 2.10.1 found **no known vulnerabilities** in the six explicitly pinned runtime requirements (`--no-deps --disable-pip`); this is not a base-OS/container audit |
| Node vulnerability audit | npm reported **0 vulnerabilities** after the dependency refresh; final clean-install audit repeated |
| Secret/generated-file review | Project-only pattern and staged-file review; no real keys, tokens, private keys, `.env`, state, binary plans, or generated dependency trees included; reviewed sanitized plan text is included above |

Test toolchain: Docker Engine 28.1.1, Compose 2.35.1, Terraform 1.9.3; final containers run Python 3.12.16, Node 22.23.5, and MySQL 8.4.13. The host has Python 3.8/Node 18, so application dependency installation, linting, and endpoint tests ran in disposable containers with the intended supported runtimes. Final uncompressed application image sizes were approximately **161 MiB orders** and **160 MiB notify**. Build tools and Node development dependencies are absent from runtime stages.

## Issues investigated and resolved

- Sandbox networking blocked downloads and Docker/plugin sockets. Authorized execution outside the sandbox allowed local builds and Terraform checks; this did not grant or use AWS account access.
- Initial HCL shorthand blocks failed formatting; they were corrected and formatting/validation rerun.
- A mocked-plan assertion depended on computed container JSON. It was removed from plan-time assertions; the notification secret boundary remains explicit in task definitions, execution policies, and the security review.
- A single `internal: true` Compose network prevented localhost port publishing. MySQL now uses the internal backend; orders joins backend/frontend, and notify uses only the frontend network. The complete integration check then passed.
- ShellCheck reported shared-library sourcing/variable diagnostics. Source annotations and documented cross-file variable uses resolved them.
- Dependency review found a deprecated ESLint version and newer application patches. Supported versions and current base-image digests were pinned and tests rerun.
- `pip-audit -r` attempted to build mysqlclient inside the intentionally compiler-free runtime. Auditing the complete pinned package list with `--no-deps --disable-pip` succeeded without adding build tools to production.
- The installed Git version lacks `git init -b`; initialization used `git init` with a main branch, and publishing instructions now work with that older Git version.
- Reusable GitHub workflow permissions were separated from the protected PR plan job so release checks cannot attempt to elevate caller permissions. Third-party actions are pinned to official upstream commit IDs.
- Migration commands now take a MySQL advisory lock; rollback requires a verified baseline and stops before updates if current service inspection fails. Production promotion validates both staging digests before copying either image.
- The 5xx denominator now sums target responses and ALB server errors, avoiding double-counting failures that already appear in RequestCount and returning zero during idle periods.
- Review of the [pinned AWS provider's parameter refresh](https://github.com/hashicorp/terraform-provider-aws/blob/v5.100.0/internal/service/ssm/parameter.go) identified the required `ssm:DescribeParameters` read permission. It uses `Resource: "*"` because [AWS does not support resource scoping for this API](https://docs.aws.amazon.com/service-authorization/latest/reference/list_ssm.html); reading parameter values remains restricted to this environment's non-secret deployment configuration. Live authorization still requires AWS verification.

## Final requirement coverage

The original sections 0–13 were reviewed against source, configuration, scripts and documentation. Every requested repository deliverable is present. The table distinguishes implemented controls from the live AWS and GitHub environment configuration prerequisites; it does not count mocked tests as live execution.

| Assessment area | Implementation / evidence |
|---|---|
| 0–1: scope and autonomy | Two minimal services and one repository; no Kubernetes, queues, frontend, auth or unrelated features; local work committed, publication authorized separately |
| 2.1: Django + MySQL | `apps/orders-api`: GET health/orders, Order ORM model, migration, idempotent samples, environment DB settings, Gunicorn, stderr/stdout logs, DEBUG false, host validation, sanitized DB failures, ten tests |
| 2.2: Node service | `apps/notify-svc`: built-in HTTP, GET health/notify, per-health-request logging, graceful signals, endpoint tests |
| 3: secure containers | Both Dockerfiles: multiple stages, digest-pinned small bases, non-root users, pinned dependencies, caching, startup commands, no secrets; `.dockerignore` files |
| 3: Compose | Three services, database health dependency, isolated database network, persistent volume, localhost ports, disposable credentials, `.env.example`, migrations and samples; builds, SQL/ORM reads, endpoints, logs and non-root integration passed |
| 4.1: networking | `infra/network.tf`: two public, two private app, two isolated DB subnets across two AZs; IGW, NAT, route tables and RDS subnet group; one staging/two production NATs with trade-off documented |
| 4.2: Fargate | `infra/ecs.tf`: cluster, separate definitions/services, private/no-public-IP tasks, 256 CPU/512 MiB, SHA images, IP target groups, circuit-breaker rollback, per-service logs, production AZ rebalancing |
| 4.3: ECR | `infra/ecr.tf`: separate encrypted immutable repositories, scanning, untagged retention policy, tagged rollback images retained; zero-task bootstrap and first-image sequence documented |
| 4.4: HTTPS and routing | `infra/alb.tf`: public ALB, configurable regional ACM certificate, HTTP redirect, HTTPS listener, exact `/orders` + `/orders/*` and `/notify` + `/notify/*` rules, default JSON 404, IP target groups with `/health`; DNS/certificate prerequisites documented |
| 4.5: RDS | `infra/database.tf`: private encrypted MySQL, required TLS, managed secret, staging Single-AZ micro/7-day backups, production Multi-AZ small/14-day backups/deletion protection; retention rationale documented |
| 4.6: secrets | RDS-managed password kept out of Terraform state/config/outputs; orders-only runtime secret injection and exact-secret IAM; no notification secret access; master-user privilege and rotation limits documented |
| 4.7: IAM and OIDC | `infra/iam.tf`: separate execution roles, scoped deployment/plan roles, exact repo/environment + audience trust; no static access keys; app task roles omitted because no application AWS calls need them |
| 4.8: security groups | `infra/security.tf`: public ALB 80/443, ALB to app ports only, orders/migration tasks to MySQL 3306 only, no public task/DB ingress, HTTPS-only task internet egress |
| 4.9: environment separation | Shared Terraform root, staging/production tfvars, one/two tasks after deployment, distinct backend keys/workspace prefixes, configurable region, names/tags, separate VPCs/resources; secure backend bootstrap documented |
| 5.1: PR validation and planning | `ci.yml` and `pull-request.yml`: Python/Node lint/tests, Docker builds, fmt/init/validate, verbose mock plans, protected read-only authenticated plans for reviewed internal PRs after AWS setup; no identity for forks; no apply job |
| 5.2: staging release | `release.yml`, `publish.sh`, `deploy.sh`: main checks, OIDC ECR authentication, SHA builds/pushes, one locked migration task, separate service updates, stability and HTTPS smoke checks; unhealthy deployment fails the job |
| 5.3: production approval/promotion | Protected `production` environment and reviewer settings documented as external configuration; exact verified staging digests copied without rebuild; controlled migrations and health verification |
| 5.4 and 7.1: rollback | `rollback.yml`, `rollback.sh`, RUNBOOK: bad deployment/current/known-good identification, artifact provenance, pair restoration, exact-revision and smoke verification, logs, failure response and nonzero status; schema changes are not reversed |
| Infrastructure/release ownership | Terraform template revisions referenced through non-secret SSM; live task definition and desired count owned by deployment scripts |
| 6: monitoring and backups | Separate CloudWatch log groups/retention and task logging; CPU >80% for five minutes, unhealthy targets >0 over multiple periods, ALB+target 5xx >5% with metric math and zero-traffic guard; 7/14-day RDS backups; rationale and optional notification actions documented |
| 7.2: PITR runbook | Required UTC recovery time/latest restorable time, new-instance restore, isolated data/schema verification, endpoint/managed-secret updates, controlled cutover, health/log checks, failure response and preservation of the original database |
| 8 and 8.1–8.4: README | Overview, accurate Mermaid with both AZs/subnet tiers/AWS integrations, structure, prerequisites, clone/Compose/endpoints/tests, Terraform/deployment, environment differences, CI/approval/rollback/security, monitoring/backups, trade-offs/future improvements, itemized regional monthly estimates and honest limitations; successful CI link included |
| 9 and 13: delivery | Required apps/infra/workflows/scripts/Compose/env example/gitignore/README/RUNBOOK present; Git history retained, public GitHub repository and ZIP delivery; clone instructions use `EA-Food-Assessment` |
| 10: validation | Application installs/lints/checks/tests, builds/Compose/MySQL/non-root/log checks, Terraform fmt/init/validate/mock plans, workflow/script checks and secret/generated-file review recorded above; successful sanitized authenticated plans linked above for both environments |
| 11: AWS safety | No live infrastructure or registry writes, no unauthorized AWS credentials, no real credentials committed; GitHub publication has separate explicit authorization |
| 12: final weighted review | IaC 30%, CI/CD/rollback 25%, security 20%, reliability 15%, communication 10% all mapped above; live verification and external setup remain explicitly separated from implementation |

## External verification still required

A deployment-ready AWS environment is still required to validate the generated roles' IAM authorization, regional RDS offerings, ACM/DNS, ALB TLS/routing, ECS deployment/circuit-breaker behavior, metric alarm transitions, and PITR. The CLI behavior tests use test doubles and the CI Terraform tests use mocked providers. Separate authenticated plans are now documented above, with local-backend and placeholder-input limitations. They do not establish live deployment success.

Before any live deployment: bootstrap the secured backend, provide actual DNS/certificate inputs, install/reuse the account OIDC provider, configure GitHub environment reviewers/branch restrictions and variables, and review fresh authenticated plans for both environments using README commands. SNS actions default to empty until an existing topic is supplied. Production database-user privilege and rotation handling are documented trade-offs. Cost totals are approximate workload estimates, with RDS rates explicitly unverified.

The local Compose environment was left healthy with disposable sample data. Downloaded tooling/dependency caches inside the project were removed after verification; lockfiles and source remain. Git preserves checkpoint commits on `main`. After local validation, publication was authorized to `omersaleh831997-create/EA-Food-Assessment`, now configured as `origin`. This authorization does not extend to AWS provisioning or ECR publishing.
