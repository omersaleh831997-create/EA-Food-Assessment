# Validation evidence and final requirement review

Validation performed locally on 3 December 2026. No AWS account was authorized for live use. Existing credential directories were not used. No Terraform apply, live AWS plan, ECR push, infrastructure creation, or GitHub publication was performed.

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
| Authenticated AWS plans | **Not executed**: no explicitly authorized account, real domain, ACM ARN, or remote backend supplied |
| Bash syntax and ShellCheck 0.10.0 | Passed for every script |
| Deployment/rollback behavior | **23 tests passed** using fake AWS CLI/curl; includes migration failure, waiter timeout cleanup, automatic rollback detection, successful pair rollback, rollback failure, bootstrap, stale manifest rejection, image promotion/digest/error handling, invalid task counts, and failed rollback lookups |
| GitHub Actions syntax | actionlint 1.7.7 passed for all four workflows |
| Documentation command syntax | Every Bash code block parsed successfully; AWS commands were reviewed against implementation and relevant official documentation |
| Python vulnerability audit | pip-audit 2.10.1 found **no known vulnerabilities** in the six explicitly pinned runtime requirements (`--no-deps --disable-pip`); this is not a base-OS/container audit |
| Node vulnerability audit | npm reported **0 vulnerabilities** after the dependency refresh; final clean-install audit repeated |
| Secret/generated-file review | Project-only pattern and staged-file review; no real keys, tokens, private keys, `.env`, state, plans, or generated dependency trees included |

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

## Requirement coverage

| Assessment area | Implementation / evidence |
|---|---|
| Minimal Django + MySQL | `apps/orders-api`: Order model, migration, idempotent sample command, ORM endpoint, database readiness/error handling, Gunicorn, environment configuration, ten tests |
| Minimal Node service | `apps/notify-svc`: built-in HTTP, health logging, notify route, graceful signals, endpoint tests |
| Secure containers | Both Dockerfiles: multiple stages, digest-pinned small bases, non-root users, dependency caching, no secrets; `.dockerignore` files |
| Compose | Three services, database health dependency, isolated database network, persistent volume, localhost ports, migrations and samples; integration passed |
| VPC and subnet separation | `infra/network.tf`: two public, two private app, two isolated DB subnets across two AZs; IGW, NAT and route tables |
| Fargate | `infra/ecs.tf`: private/no-public-IP tasks, 256 CPU/512 MiB, IP target groups, circuit-breaker rollback, per-service logs, production AZ rebalancing |
| Registry and initial deployment | `infra/ecr.tf`: encrypted immutable repositories, scanning, untagged expiry; zero-task bootstrap and SHA releases documented |
| HTTPS and routing | `infra/alb.tf`: configurable ACM certificate, HTTP redirect, HTTPS listener, separate `/orders*` and `/notify*` rules, default JSON 404, `/health` checks |
| RDS | `infra/database.tf`: private encrypted MySQL, required TLS, managed secret, configurable backups, Multi-AZ/deletion protection in production |
| Secret boundary | Orders-only runtime secret injection and exact-secret IAM; notification has neither database secrets nor database network access |
| IAM and OIDC | `infra/iam.tf`: separate execution roles, scoped deployment/plan roles, exact repo/environment + audience trust; no static access keys; no unused app task roles |
| Security groups | `infra/security.tf`: ALB to app ports only, orders to MySQL only, no public task/DB ingress, HTTPS-only task internet egress |
| Environment separation | Shared Terraform root, two tfvars, distinct backend keys/workspace prefixes, names/tags, separate VPCs and resources |
| PR validation and planning | `ci.yml` and `pull-request.yml`: lint/tests/builds/Compose/Terraform validation, protected read-only real plans for reviewed internal PRs; no identity for forks |
| Staging release | `release.yml`, `publish.sh`, `deploy.sh`: repeat checks, SHA push, one migration task, both services, stability and HTTPS smoke checks |
| Production approval/promotion | Protected `production` environment setup documented; same verified staging digests copied without rebuild; controlled migrations and health verification |
| Operational rollback | `rollback.yml`, `rollback.sh`: artifact provenance, current/previous ARNs, pair restoration, exact-revision verification, nonzero failure; 23 behavior tests |
| Infrastructure/release ownership | Terraform template revisions referenced through non-secret SSM; live task definition and desired count owned by deployment scripts |
| Monitoring | `infra/monitoring.tf`: per-service CPU and unhealthy-target alarms, ALB+target 5xx metric math with zero-traffic guard, configurable notification actions |
| Recovery procedures | `RUNBOOK.md`: current/known-good releases, logs/stability, failure response, new-instance PITR, restore verification, managed secret cutover, preserve source |
| Communication | README architecture Mermaid, setup, tests, bootstrap, workflows/approvals, trade-offs, limits, future improvements, per-environment cost breakdown |
| Safety | No live infrastructure or registry writes, no credentials committed; publication was separately authorized after local validation |

## External verification still required

A valid AWS environment is required to validate actual IAM authorization, regional RDS offerings, ACM/DNS, ALB TLS/routing, ECS deployment/circuit-breaker behavior, metric alarm transitions, and PITR. The CLI behavior tests use test doubles; the Terraform runs use mocked providers. Neither is a live AWS test, and there is no fabricated plan output.

Before any live deployment: bootstrap the secured backend, provide actual DNS/certificate inputs, install/reuse the account OIDC provider, configure GitHub environment reviewers/branch restrictions and variables, and review fresh authenticated plans for both environments using README commands. SNS actions default to empty until an existing topic is supplied. Production database-user privilege and rotation handling are documented trade-offs. Cost totals are approximate workload estimates, with RDS rates explicitly unverified.

The local Compose environment was left healthy with disposable sample data. Downloaded tooling/dependency caches inside the project were removed after verification; lockfiles and source remain. Git preserves checkpoint commits on `main`. After local validation, publication was authorized to `omersaleh831997-create/EA-Food-Assessment`, now configured as `origin`. This authorization does not extend to AWS provisioning or ECR publishing.
