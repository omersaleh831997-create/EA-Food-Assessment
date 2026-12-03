# Implementation checkpoint

The assignment is implemented in this repository. All work stays local: do not
provision AWS resources, use existing AWS credentials, push images to ECR, or
publish/push this repository without explicit authorization.

## Saved milestones

- `52a4026`: original complete application, infrastructure, workflow and runbook implementation.
- `35dbe61`: separated protected PR plans from reusable read-only CI checks.
- Latest migration/release hardening commit: MySQL advisory lock, verified rollback
  baselines, removal of stale success manifests, cleanup wait, and complete digest
  validation before production promotion.

## Most recent evidence

- 10 Django tests and Ruff passed.
- 21 deployment/rollback/promotion tests passed using fake AWS/Docker commands.
- Real MySQL integration passed, including rejection of a competing migration and
  success after releasing the advisory lock.
- ShellCheck and Bash syntax passed; four GitHub workflows passed actionlint.
- Earlier Terraform fmt/init/validate and three mocked-provider plans passed.
- Both applications are running locally as non-root with read-only filesystems.
- No live AWS plans or deployments were executed; external prerequisites remain
  documented in README and RUNBOOK.

## Current review work

Continue from these files and Git history, not a new implementation. Next checks:

1. Third-party GitHub Actions now use commit SHAs resolved from official tags; rerun workflow validation before committing.
2. Strengthen Terraform input and security-boundary tests without using AWS.
3. Reconcile documentation/test counts, remove generated artifacts, and commit.

See VALIDATION.md for the detailed requirement matrix and evidence. Before a
checkpoint, run `git diff --check`, commit completed changes, and update this file.
